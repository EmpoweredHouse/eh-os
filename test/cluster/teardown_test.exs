defmodule Ehos.Cluster.TeardownTest do
  # D-100's confirmation, on the local cluster: a deployment in an ephemeral environment that asks
  # its data dropped, once it and its environment are deleted as the governance plane deletes them,
  # leaves no schema, no role, no password and no entry in the apps Database behind, and its
  # namespace goes after it, also when the namespace has room for nothing but the running workload
  # (#642); the same deployment in a production environment keeps its data. The
  # reclaim Job runs EHOS's own image as the schema's owner, and the operator's admission policy
  # and Role let it do exactly this.
  #
  # Async: its environments, schemas and roles are its own, and so is the namespace it fills: the
  # quota it writes is its environment's. Its images are never pulled, so it holds no connection
  # to `shared` but the operator's grants and reclaim Jobs', and it stops nothing it shares.
  use Ehos.ClusterCase, async: true

  alias Ehos.Cluster.Room

  @moduletag :tmp_dir
  @moduletag evidence: "D-100"
  @moduletag timeout: :timer.minutes(10)

  @data "ehos-data"
  @instance "shared"

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-teardown-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    suffix = System.unique_integer([:positive])

    cases =
      for {type, prefix} <- [
            {"ephemeral", "cluster-test-reclaim"},
            {"production", "cluster-test-keep"}
          ] do
        environment = "#{prefix}-#{suffix}"
        app = "rc#{suffix}"

        %{
          type: type,
          environment: environment,
          app: app,
          schema: "ehos_#{app}_#{String.replace(environment, "-", "_")}",
          deployment: "#{app}-#{environment}"
        }
      end

    for c <- cases do
      manifest = put_in(environment(c.environment), ["spec", "type"], c.type)
      kubectl!(["-n", namespace(), "apply", "-f", write!(manifest, dir)])
    end

    for c <- cases do
      await("ehos-env-#{c.environment} was not made", 90, fn ->
        match?({_output, 0}, kubectl(["get", "namespace", "ehos-env-#{c.environment}"]))
      end)

      deploy!(c, dir)
    end

    on_exit(fn ->
      for c <- cases do
        kubectl(["-n", namespace(), "delete", "ehosdeployment", c.deployment, "--wait=false"])
        kubectl(["-n", namespace(), "delete", "ehosenvironment", c.environment, "--wait=false"])
        drop_binding_data(c.schema)
      end

      File.rm_rf!(dir)
    end)

    for c <- cases do
      await("#{c.deployment} was not provisioned", 240, fn -> data_ready(c) == "Provisioned" end)
    end

    [ephemeral, production] = cases
    %{ephemeral: ephemeral, production: production}
  end

  # As the governance plane writes it for an ephemeral environment (D-100), here in both.
  defp deploy!(c, dir) do
    manifest = %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{
        "name" => c.deployment,
        "labels" => %{
          "ehos.empowered.house/application" => c.app,
          "ehos.empowered.house/environment" => c.environment
        }
      },
      "spec" => %{
        "application" => c.app,
        "environment" => c.environment,
        "image" => "ghcr.io/empoweredhouse/#{c.app}@sha256:" <> String.duplicate("a", 64),
        "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"},
        # An address, in ehos-addresses, which goes with the deployment (D-117, #828).
        "serves" => [%{"name" => "web", "port" => 4000, "public" => true}],
        "data" => %{"resource" => @instance, "schema" => c.schema, "reclaim" => "delete"}
      }
    }

    kubectl!([
      "--as",
      service_account("governance"),
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(manifest, dir)
    ])
  end

  defp data_ready(c) do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "ehosdeployment",
      c.deployment,
      "-o",
      ~s|jsonpath={.status.conditions[?(@.type=="DataReady")].reason}|
    ])
    |> last_line()
  end

  # What PostgreSQL holds of the binding, asked as the instance's superuser inside its pod.
  defp held(c) do
    query =
      "SELECT (SELECT count(*) FROM pg_namespace WHERE nspname = '#{c.schema}') || ',' || " <>
        "(SELECT count(*) FROM pg_roles WHERE rolname IN ('#{c.schema}_owner', '#{c.schema}_app'))"

    kubectl_stdout!([
      "-n",
      @data,
      "exec",
      "#{@instance}-1",
      "-c",
      "postgres",
      "--",
      "psql",
      "-d",
      "apps",
      "-tAc",
      query
    ])
    |> last_line()
  end

  defp gone?(args), do: match?({_output, status} when status != 0, kubectl(args))

  defp delete_as_governance!(kind, name) do
    kubectl!([
      "--as",
      service_account("governance"),
      "-n",
      namespace(),
      "delete",
      kind,
      name,
      "--wait=false"
    ])
  end

  defp passwords(c) do
    for role <- ["owner", "app"],
        not gone?([
          "-n",
          @data,
          "get",
          "secret",
          "ehos-role-" <> String.replace("#{c.schema}_#{role}", "_", "-")
        ]),
        do: role
  end

  defp in_database?(c) do
    kubectl!([
      "-n",
      @data,
      "get",
      "database",
      "#{@instance}-apps",
      "-o",
      "jsonpath={.spec.schemas[*].name}"
    ])
    |> String.contains?(c.schema)
  end

  # #642: room in the namespace for the reclaim Job and nothing more, as on a node whose CPU is all
  # requested, so the Job fits only once the workload, which requests some, has stopped. The Job's
  # own request, not a container's default: the local cluster lowers that (#919).
  defp full(c, dir) do
    await("#{c.app}'s workload made no pod", 120, fn -> workload_pods(c) != [] end)

    quota = %{
      "apiVersion" => "v1",
      "kind" => "ResourceQuota",
      "metadata" => %{"name" => "cluster-test-full", "namespace" => "ehos-env-#{c.environment}"},
      "spec" => %{"hard" => %{"requests.cpu" => Room.grants_job()["requests"]["cpu"]}}
    }

    kubectl!(["apply", "-f", write!(quota, dir)])
  end

  defp workload_pods(c) do
    kubectl!([
      "-n",
      "ehos-env-#{c.environment}",
      "get",
      "pods",
      "-l",
      "ehos.empowered.house/application=#{c.app},app.kubernetes.io/component=workload",
      "-o",
      "name"
    ])
    |> String.split("\n", trim: true)
    |> Enum.filter(&String.starts_with?(&1, "pod/"))
  end

  test "an ephemeral environment taken down leaves nothing of its data, and its namespace goes after",
       %{ephemeral: c, tmp_dir: dir} do
    # A table the first migration would make, as the owner, through the instance's superuser here.
    kubectl!([
      "-n",
      @data,
      "exec",
      "#{@instance}-1",
      "-c",
      "postgres",
      "--",
      "psql",
      "-d",
      "apps",
      "-c",
      "CREATE TABLE #{c.schema}.kept (id int); ALTER TABLE #{c.schema}.kept OWNER TO #{c.schema}_owner"
    ])

    assert held(c) == "1,2"
    full(c, dir)
    await("#{c.app} has no address in ehos-addresses", 60, fn -> addresses(c) != [] end)

    delete_as_governance!("ehosdeployment", c.deployment)
    delete_as_governance!("ehosenvironment", c.environment)

    await("#{c.deployment} was not let go", 240, fn ->
      gone?(["-n", namespace(), "get", "ehosdeployment", c.deployment])
    end)

    assert held(c) == "0,0"
    assert passwords(c) == []
    refute in_database?(c)

    await("ehos-env-#{c.environment} did not go after its deployment", 180, fn ->
      gone?(["get", "namespace", "ehos-env-#{c.environment}"])
    end)

    assert addresses(c) == []
  end

  # What ehos-addresses holds for the environment: the Services and Ingresses of its addresses.
  defp addresses(c) do
    kubectl!([
      "-n",
      "ehos-addresses",
      "get",
      "ingress,service",
      "-l",
      "ehos.empowered.house/environment=#{c.environment}",
      "-o",
      "name"
    ])
    |> String.split("\n", trim: true)
    |> Enum.filter(&String.contains?(&1, "/"))
  end

  test "a production environment's deployment keeps its data, whatever its spec asks",
       %{production: c} do
    assert held(c) == "1,2"

    delete_as_governance!("ehosdeployment", c.deployment)

    await("#{c.deployment} was not let go", 180, fn ->
      gone?(["-n", namespace(), "get", "ehosdeployment", c.deployment])
    end)

    assert held(c) == "1,2"
    assert passwords(c) == ["owner", "app"]
    assert in_database?(c)
    assert addresses(c) == []
  end
end
