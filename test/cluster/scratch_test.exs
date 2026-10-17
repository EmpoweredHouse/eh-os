defmodule Ehos.Cluster.ScratchTest do
  # #586 on the local cluster: a workload that writes more to its /tmp than the installation's
  # size limit is evicted by the kubelet, alone, and the server's disk is not filled. The
  # environment's quota and limits bound ephemeral-storage, so every container is given a request
  # and a limit of it by its LimitRange.
  #
  # Two applications share a production environment, both `ehos-ledger`'s image by digest: `ledger`
  # as it is, and `scratch`, whose migration writes 640Mi to /tmp, past the chart's 512Mi, and then
  # waits. The deployments are written as the governance plane writes them, as its service account,
  # as test/cluster/seed_test.exs does. Nothing is written to the disk of the machine the tests run
  # on but this pod's scratch volume, which the kubelet removes with the pod.
  use Ehos.ClusterCase, async: false

  alias Ehos.Dev.ServerCheck

  @moduletag timeout: :timer.minutes(12)

  @instance "shared"
  @image ServerCheck.ledger_image()

  # 640 chunks of 1Mi, random so no filesystem stores them as less; then it waits to be evicted.
  @fill [
    "/app/bin/ledger",
    "eval",
    """
    chunk = :rand.bytes(1_048_576)
    {:ok, file} = :file.open(~c"/tmp/fill", [:write, :raw, :binary])
    for _ <- 1..640, do: :ok = :file.write(file, chunk)
    :ok = :file.sync(file)
    Process.sleep(:infinity)
    """
  ]

  setup_all do
    require_pull_credential!(@image)
    dir = Path.join(System.tmp_dir!(), "ehos-scratch-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    environment = "cluster-test-scratch-#{System.unique_integer([:positive])}"
    schema = fn application -> "ehos_#{application}_#{String.replace(environment, "-", "_")}" end

    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(environment), dir)])

    # As test/cluster/seed_test.exs does: asked, not waited for; the operator drops each schema.
    on_exit(fn ->
      for application <- ["ledger", "scratch"] do
        kubectl(
          ["-n", namespace(), "delete", "ehosdeployment", "#{application}-#{environment}"] ++
            ["--wait=false"]
        )
      end

      kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])
      File.rm_rf!(dir)
    end)

    await("ehos-env-#{environment} was not made", 90, fn ->
      match?({_output, 0}, kubectl(["get", "namespace", "ehos-env-#{environment}"]))
    end)

    deploy!(environment, "ledger", ["/app/bin/migrate"], schema.("ledger"), dir)

    await("ledger did not become ready", 300, fn ->
      condition(environment, "ledger") == "Applied" and
        match?([_pod], pods(environment, "ledger"))
    end)

    [neighbour] = pods(environment, "ledger")
    # What a cluster that keeps what earlier runs did had evicted before.
    before = evicted()
    deploy!(environment, "scratch", @fill, schema.("scratch"), dir)

    %{environment: environment, neighbour: neighbour, before: before}
  end

  defp deploy!(environment, application, migrate, schema, dir) do
    manifest = %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{
        "name" => "#{application}-#{environment}",
        "labels" => %{
          "ehos.empowered.house/application" => application,
          "ehos.empowered.house/environment" => environment
        }
      },
      "spec" => %{
        "application" => application,
        "environment" => environment,
        "image" => @image,
        "serves" => [%{"name" => "web", "port" => 4000, "public" => false}],
        "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"},
        "migrate" => migrate,
        "data" => %{"resource" => @instance, "schema" => schema, "reclaim" => "delete"}
      }
    }

    kubectl!(
      ["--as", service_account("governance"), "-n", namespace(), "apply", "-f"] ++
        [write!(manifest, dir)]
    )
  end

  defp condition(environment, application) do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "ehosdeployment",
      "#{application}-#{environment}",
      "-o",
      ~s|jsonpath={.status.conditions[?(@.type=="Ready")].reason}|
    ])
    |> last_line()
  end

  defp pods(environment, application) do
    environment
    |> workload_pods(application)
    |> Enum.filter(&(&1["status"]["phase"] == "Running"))
    |> Enum.map(& &1["metadata"]["name"])
  end

  defp workload_pods(environment, application) do
    kubectl!([
      "-n",
      "ehos-env-#{environment}",
      "get",
      "pods",
      "-l",
      "ehos.empowered.house/application=#{application},app.kubernetes.io/component=workload",
      "-o",
      "json"
    ])
    |> Jason.decode!()
    |> Map.fetch!("items")
  end

  # Every pod in the cluster the kubelet evicted, as {namespace, name, message}.
  defp evicted do
    kubectl!(["get", "pods", "--all-namespaces", "-o", "json"])
    |> Jason.decode!()
    |> Map.fetch!("items")
    |> Enum.filter(&(&1["status"]["reason"] == "Evicted"))
    |> Enum.map(&{&1["metadata"]["namespace"], &1["metadata"]["name"], &1["status"]["message"]})
  end

  test "the environment's quota and limits bound ephemeral-storage, which every container is given",
       %{environment: environment} do
    hard =
      kubectl!([
        "-n",
        "ehos-env-#{environment}",
        "get",
        "resourcequota",
        "ehos-environment",
        "-o",
        "jsonpath={.spec.hard}"
      ])
      |> last_line()
      |> Jason.decode!()

    assert %{"requests.ephemeral-storage" => _, "limits.ephemeral-storage" => _} = hard

    [pod] = workload_pods(environment, "ledger")
    spec = pod["spec"]

    for container <- spec["initContainers"] ++ spec["containers"] do
      assert container["resources"]["requests"]["ephemeral-storage"], container["name"]
      assert container["resources"]["limits"]["ephemeral-storage"], container["name"]
    end

    assert %{"name" => "tmp", "emptyDir" => %{"sizeLimit" => "512Mi"}} in spec["volumes"]
  end

  test "a workload that writes past its /tmp's limit is evicted, alone",
       %{environment: environment, neighbour: neighbour, before: before} do
    namespace = "ehos-env-#{environment}"

    await("scratch was not evicted", 300, fn ->
      Enum.any?(evicted(), &match?({^namespace, "scratch-" <> _, _}, &1))
    end)

    assert [{^namespace, "scratch-" <> _, message} | _] =
             Enum.filter(evicted(), &(elem(&1, 0) == namespace))

    assert message =~ ~s|Usage of EmptyDir volume "tmp" exceeds the limit "512Mi"|

    # Nothing else in the cluster was evicted: not the application beside it, not EHOS.
    assert Enum.reject(evicted() -- before, &match?({^namespace, "scratch-" <> _, _}, &1)) == []

    assert [%{"metadata" => %{"name" => ^neighbour}, "status" => status}] =
             workload_pods(environment, "ledger")

    assert status["phase"] == "Running"
    assert Enum.all?(status["containerStatuses"], &(&1["restartCount"] == 0))
  end
end
