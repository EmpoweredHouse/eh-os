defmodule Ehos.Cluster.SecretsFailoverTest do
  # D-99's failure mode FM-29 on the local cluster, and OpenBao's restart (#469): with OpenBao
  # stopped, EHOS keeps answering, a deployment of another version of a secret waits, reported,
  # and the workload keeps the Secret it runs with and restarts with it; started again, OpenBao is
  # unsealed, holds what it held, and the version asked for is given.
  #
  # One stop serves all of it: each stop and start of OpenBao costs minutes, and a start from no
  # pod is a restart as a deleted pod's is, from the same storage. The deployment is written as
  # the governance plane writes it, as its service account, as in secrets_test.exs, which holds
  # what the operator gives while OpenBao runs.
  #
  # Not async: it stops OpenBao, which every test that writes or reads a secret needs. In the
  # failover tier (D-183): it stops a platform part.
  use Ehos.ClusterCase, async: false, tier: :cluster_failover

  import Ehos.OpenBao

  alias Ehos.Cluster.SecretStore

  @moduletag :tmp_dir
  @moduletag evidence: "D-99"
  @moduletag timeout: :timer.minutes(10)

  @openbao "ehos-openbao"
  @workload "ehos.empowered.house/application=probe,app.kubernetes.io/component=workload"

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-secrets-fo-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    environment = "cluster-test-sec-f-#{System.unique_integer([:positive])}"
    path = SecretStore.environment_path(environment, "probe", "smtp_password")

    rollout!()

    with_port_forward(namespace(), "service/#{@openbao}", 8200, fn port ->
      as_governance(dir, port, fn ->
        for value <- ["first", "second"], do: {:ok, _version} = SecretStore.write(path, value)
      end)
    end)

    on_exit(fn ->
      kubectl([
        "-n",
        namespace(),
        "delete",
        "ehosdeployment",
        "probe-#{environment}",
        "--ignore-not-found",
        "--wait=false"
      ])

      kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])

      with_port_forward(namespace(), "service/#{@openbao}", 8200, fn port ->
        as_governance(dir, port, fn -> SecretStore.delete(path) end)
      end)

      File.rm_rf!(dir)
    end)

    manifest = put_in(environment(environment), ["spec", "type"], "production")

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

    apply_deployment!(dir, image, environment, path, 2)

    %{dir: dir, image: image, environment: environment, path: path}
  end

  test "with OpenBao stopped, EHOS answers and a workload keeps and restarts with its Secret; started again, OpenBao gives what it held",
       c do
    await_given(c.environment, "second")

    scale!(0)
    on_exit(fn -> scale!(1) end)

    await("OpenBao's pod did not stop", 90, fn ->
      kubectl!(["-n", namespace(), "get", "pods", "-l", component(), "-o", "name"])
      |> String.trim()
      |> Kernel.==("")
    end)

    # The governance plane's readiness reaches the database, never OpenBao.
    assert kubectl!([
             "-n",
             namespace(),
             "get",
             "deployment/ehos-governance",
             "-o",
             "jsonpath={.status.readyReplicas}"
           ])
           |> last_line()
           |> String.to_integer() > 0

    assert get("/").status == 200

    # FM-29: a deployment of another version waits, reported, and the workload keeps the Secret
    # it runs with.
    running = referenced(c.environment)
    apply_deployment!(c.dir, c.image, c.environment, c.path, 1)

    await("the operator did not report OpenBao unavailable", 90, fn ->
      ready_reason(c.environment) == "SecretsUnavailable"
    end)

    assert referenced(c.environment) == running
    assert Map.get(given(c.environment), running) == "second"

    # Its pod deleted, the next one starts with the Secret it ran with.
    ns = "ehos-env-#{c.environment}"
    kubectl!(["-n", ns, "delete", "pod", "-l", @workload, "--wait=false"])

    await("the workload's pod did not start again", 90, fn ->
      pods = json!(["-n", ns, "get", "pod", "-l", @workload, "-o", "json"])["items"]

      Enum.any?(pods, fn pod ->
        is_nil(get_in(pod, ["metadata", "deletionTimestamp"])) and
          Enum.all?(get_in(pod, ["status", "containerStatuses"]) || [%{}], fn status ->
            reason = get_in(status, ["state", "waiting", "reason"])
            status != %{} and reason not in ["CreateContainerConfigError", "ContainerCreating"]
          end)
      end)
    end)

    # Started again from its storage, OpenBao is unsealed, and the first version it held reaches
    # the workload.
    scale!(1)

    assert {_status, 0} =
             kubectl(["-n", namespace(), "exec", "deployment/#{@openbao}", "--", "bao", "status"])

    await_given(c.environment, "first")
  end

  defp apply_deployment!(dir, image, environment, path, version) do
    deployment = %{
      "apiVersion" => "#{Ehos.Cluster.group()}/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{"name" => "probe-#{environment}"},
      "spec" => %{
        "application" => "probe",
        "environment" => environment,
        "image" => image,
        "serves" => [%{"name" => "web", "port" => 4000, "public" => false}],
        "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"},
        "secrets" => [
          %{"name" => "smtp_password", "path" => path, "version" => version, "pinned" => false}
        ]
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

  defp scale!(replicas) do
    kubectl!(["-n", namespace(), "scale", "deployment/#{@openbao}", "--replicas=#{replicas}"])
    if replicas > 0, do: rollout!()
  end

  defp component, do: "app.kubernetes.io/component=openbao"

  defp rollout! do
    kubectl!(["-n", namespace(), "rollout", "status", "deployment/#{@openbao}", "--timeout=3m"])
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

  # The value of each Secret of probe's secrets in `environment`, by the Secret's name.
  defp given(environment) do
    json!([
      "-n",
      "ehos-env-#{environment}",
      "get",
      "secret",
      "-l",
      "ehos.empowered.house/application=probe,app.kubernetes.io/component=secrets",
      "-o",
      "json"
    ])["items"]
    |> Map.new(fn secret ->
      {secret["metadata"]["name"], Base.decode64!(secret["data"]["SMTP_PASSWORD"])}
    end)
  end

  # The Secret the workload's serving container takes SMTP_PASSWORD from.
  defp referenced(environment) do
    deployment =
      json!(["-n", "ehos-env-#{environment}", "get", "deployment", "probe", "-o", "json"])

    [container] = deployment["spec"]["template"]["spec"]["containers"]
    variable = Enum.find(container["env"], &(&1["name"] == "SMTP_PASSWORD"))
    variable["valueFrom"]["secretKeyRef"]["name"]
  end

  defp await_given(environment, value) do
    await("probe in #{environment} was not given #{value}", 120, fn ->
      match?(
        {_output, 0},
        kubectl(["-n", "ehos-env-#{environment}", "get", "deployment", "probe"])
      ) and Map.get(given(environment), referenced(environment)) == value
    end)
  end

  defp ready_reason(environment) do
    json!(["-n", namespace(), "get", "ehosdeployment", "probe-#{environment}", "-o", "json"])
    |> get_in(["status", "conditions"])
    |> List.wrap()
    |> Enum.find_value(&(&1["type"] == "Ready" && &1["reason"]))
  end
end
