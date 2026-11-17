defmodule Ehos.Cluster.SecretsTest do
  # D-99, #503's closing evidence on the local cluster: a deployment's secrets, written to OpenBao by
  # the governance plane's role, reach its workload through the operator, each environment its own
  # value and never another's (FM-23); a deployment pinned to a version keeps it after a newer one
  # is set (FM-25). secrets_failover_test.exs holds FM-29, with OpenBao stopped.
  #
  # The deployments are written as the governance plane writes them, as its service account: which
  # path and version a deployment resolves to is the governance plane's decision, shown by
  # test/ehos/deployment_secrets_test.exs; this shows what the operator does with it. The image is
  # EHOS's own, by digest, as in workload_test.exs: what runs is not the subject here, what it is
  # given is.
  #
  # Async: it makes its own environments, deployments and paths in OpenBao, and stops nothing it
  # shares. Its ephemeral environment is written to the cluster, not made through the governance
  # plane, which counts D-98's environments in its own database: it takes none of an
  # application's.
  use Ehos.ClusterCase, async: true

  import Ehos.OpenBao

  alias Ehos.Cluster.SecretStore

  @moduletag :tmp_dir
  @moduletag evidence: "D-99"
  @moduletag timeout: :timer.minutes(10)

  @openbao "ehos-openbao"

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-secrets-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    suffix = System.unique_integer([:positive])
    production = "cluster-test-sec-p-#{suffix}"
    ephemeral = "cluster-test-sec-e-#{suffix}"
    template = "cluster-test-tpl-#{suffix}"

    paths = %{
      production: SecretStore.environment_path(production, "probe", "smtp_password"),
      pinned: SecretStore.environment_path(production, "pinned", "smtp_password"),
      default: SecretStore.template_path(template, "probe", "smtp_password")
    }

    with_port_forward(namespace(), "service/#{@openbao}", 8200, fn port ->
      as_governance(dir, port, fn ->
        for {path, values} <- [
              {paths.production, ["production-1", "production-2"]},
              {paths.pinned, ["pinned-1", "pinned-2"]},
              {paths.default, ["default-1"]}
            ],
            value <- values,
            do: {:ok, _version} = SecretStore.write(path, value)
      end)
    end)

    deployments = [
      {"probe", production, [secret(paths.production, 2, false)]},
      {"pinned", production, [secret(paths.pinned, 1, true)]},
      {"probe", ephemeral, [secret(paths.default, 1, false)]}
    ]

    on_exit(fn ->
      for {application, environment, _secrets} <- deployments do
        kubectl([
          "-n",
          namespace(),
          "delete",
          "ehosdeployment",
          "#{application}-#{environment}",
          "--ignore-not-found",
          "--wait=false"
        ])
      end

      for environment <- [production, ephemeral],
          do:
            kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])

      with_port_forward(namespace(), "service/#{@openbao}", 8200, fn port ->
        as_governance(dir, port, fn ->
          for path <- Map.values(paths), do: SecretStore.delete(path)
        end)
      end)

      File.rm_rf!(dir)
    end)

    for {environment, type} <- [{production, "production"}, {ephemeral, "ephemeral"}] do
      manifest = put_in(environment(environment), ["spec", "type"], type)

      kubectl!([
        "--as",
        service_account("governance"),
        "-n",
        namespace(),
        "apply",
        "-f",
        write!(manifest, dir)
      ])

      await("ehos-env-#{environment} was not made", 60, fn ->
        match?({_output, 0}, kubectl(["get", "namespace", "ehos-env-#{environment}"]))
      end)
    end

    image =
      kubectl!([
        "-n",
        namespace(),
        "get",
        "deployment",
        "ehos-operator",
        "-o",
        "jsonpath={.spec.template.spec.containers[0].image}"
      ])
      |> last_line()

    for {application, environment, secrets} <- deployments,
        do: apply_deployment!(dir, image, application, environment, secrets)

    %{dir: dir, image: image, production: production, ephemeral: ephemeral, paths: paths}
  end

  defp secret(path, version, pinned) do
    %{"name" => "smtp_password", "path" => path, "version" => version, "pinned" => pinned}
  end

  defp apply_deployment!(dir, image, application, environment, secrets) do
    deployment = %{
      "apiVersion" => "#{Ehos.Cluster.group()}/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{"name" => "#{application}-#{environment}"},
      "spec" => %{
        "application" => application,
        "environment" => environment,
        "image" => image,
        "serves" => [%{"name" => "web", "port" => 4000, "public" => false}],
        "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"},
        "secrets" => secrets
      }
    }

    kubectl!([
      "--as",
      service_account("governance"),
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(deployment, dir)
    ])
  end

  # As the governance plane's server does, with a token for OpenBao's audience.
  defp as_governance(dir, port, fun) do
    token = Path.join(dir, "governance.token")

    File.write!(
      token,
      kubectl!([
        "-n",
        namespace(),
        "create",
        "token",
        "ehos-governance",
        "--duration",
        "10m",
        "--audience",
        @openbao
      ])
      |> last_line()
    )

    Ehos.OpenBao.stub_openbao_settings(
      url: "https://127.0.0.1:#{port}",
      role: "ehos-governance",
      ca_file: ca!(dir),
      token_file: token
    )

    stub_openbao_at("#{@openbao}.#{namespace()}.svc")
    fun.()
  end

  defp ca!(dir) do
    path = Path.join(dir, "openbao-ca.crt")

    unless File.exists?(path) do
      kubectl!([
        "-n",
        namespace(),
        "get",
        "secret",
        "#{@openbao}-ca",
        "-o",
        ~s|jsonpath={.data.ca\\.crt}|
      ])
      |> last_line()
      |> Base.decode64!()
      |> then(&File.write!(path, &1))
    end

    path
  end

  defp json!(args), do: args |> kubectl!() |> Jason.decode!()

  # The value of each Secret of `application`'s secrets in `environment`, by the Secret's name.
  defp given(application, environment) do
    json!([
      "-n",
      "ehos-env-#{environment}",
      "get",
      "secret",
      "-l",
      "ehos.empowered.house/application=#{application},app.kubernetes.io/component=secrets",
      "-o",
      "json"
    ])["items"]
    |> Map.new(fn secret ->
      {secret["metadata"]["name"], Base.decode64!(secret["data"]["SMTP_PASSWORD"])}
    end)
  end

  # The Secret the workload's serving container takes SMTP_PASSWORD from.
  defp referenced(application, environment) do
    deployment =
      json!(["-n", "ehos-env-#{environment}", "get", "deployment", application, "-o", "json"])

    [container] = deployment["spec"]["template"]["spec"]["containers"]
    variable = Enum.find(container["env"], &(&1["name"] == "SMTP_PASSWORD"))
    variable["valueFrom"]["secretKeyRef"]["name"]
  end

  defp await_given(application, environment, value) do
    await("#{application} in #{environment} was not given #{value}", 120, fn ->
      match?(
        {_output, 0},
        kubectl(["-n", "ehos-env-#{environment}", "get", "deployment", application])
      ) and
        Map.get(given(application, environment), referenced(application, environment)) == value
    end)
  end

  test "each environment's workload is given its own value, and a pinned one its version", c do
    # FM-23: production its own value, the ephemeral environment its template's default.
    await_given("probe", c.production, "production-2")
    await_given("probe", c.ephemeral, "default-1")
    refute "default-1" in Map.values(given("probe", c.production))
    refute "production-2" in Map.values(given("probe", c.ephemeral))

    # FM-25: pinned to its first version, though a second is set.
    await_given("pinned", c.production, "pinned-1")
  end
end
