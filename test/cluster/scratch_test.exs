defmodule Ehos.Cluster.ScratchTest do
  # #586 on the local cluster: a workload that writes more to its /tmp than the installation's
  # size limit is evicted by the kubelet, alone, and the server's disk is not filled. The
  # environment's quota and limits bound ephemeral-storage, so every container is given a request
  # and a limit of it by its LimitRange.
  #
  # Two applications share a production environment, both `ehos-ledger`'s image by digest: `ledger`
  # as it is, and `scratch`, whose migration writes 640Mi to its /tmp, past the chart's 512Mi, and
  # then waits. The migration's /tmp is a volume of its own, `init-tmp`, apart from the serving
  # container's (#576): the serving container runs its image's command, which writes nothing there.
  # The deployments are written as the governance plane writes them, as its service account, as
  # test/cluster/seed_test.exs does. Nothing is written to the disk of the machine the tests run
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
    |> json()
    |> Map.fetch!("items")
  end

  # Every pod in the cluster the kubelet evicted, as {namespace, name, message}.
  defp evicted do
    kubectl!(["get", "pods", "--all-namespaces", "-o", "json"])
    |> json()
    |> Map.fetch!("items")
    |> Enum.filter(&(&1["status"]["reason"] == "Evicted"))
    |> Enum.map(&{&1["metadata"]["namespace"], &1["metadata"]["name"], &1["status"]["message"]})
  end

  # The scratch deployment's status, and its namespace's pods and events, for a test that failed.
  defp state(environment) do
    {deployment, _status} =
      kubectl([
        "-n",
        namespace(),
        "get",
        "ehosdeployment",
        "scratch-#{environment}",
        "-o",
        "yaml"
      ])

    {pods, _status} = kubectl(["-n", "ehos-env-#{environment}", "get", "pods", "-o", "wide"])
    {described, _status} = kubectl(["-n", "ehos-env-#{environment}", "describe", "pods"])

    {events, _status} =
      kubectl(["-n", "ehos-env-#{environment}", "get", "events", "--sort-by=.lastTimestamp"])

    {object_events, _status} =
      kubectl([
        "-n",
        namespace(),
        "get",
        "events",
        "--field-selector=involvedObject.name=scratch-#{environment}"
      ])

    Enum.join([deployment, object_events, pods, described, events], "\n")
  end

  # kubectl merges its warnings into the output: the object is what follows them.
  defp json(output) do
    {start, _length} = :binary.match(output, "{")
    output |> binary_part(start, byte_size(output) - start) |> Jason.decode!()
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

    assert [_pod] = workload_pods(environment, "ledger")

    # Every pod in the namespace, the workloads' and the grants Jobs' alike, every container of
    # them, init containers included; and every scratch volume is bounded.
    pods =
      kubectl!(["-n", "ehos-env-#{environment}", "get", "pods", "-o", "json"])
      |> json()
      |> Map.fetch!("items")

    assert Enum.any?(pods, &(&1["metadata"]["labels"]["job-name"] != nil))

    for pod <- pods,
        container <- (pod["spec"]["initContainers"] || []) ++ pod["spec"]["containers"] do
      name = "#{pod["metadata"]["name"]}/#{container["name"]}"
      assert container["resources"]["requests"]["ephemeral-storage"], name
      assert container["resources"]["limits"]["ephemeral-storage"], name
    end

    for pod <- pods, %{"emptyDir" => dir} <- pod["spec"]["volumes"] do
      assert dir == %{"sizeLimit" => "512Mi"}, pod["metadata"]["name"]
    end
  end

  test "a workload that writes past its /tmp's limit is evicted, alone",
       %{environment: environment, neighbour: neighbour, before: before} do
    namespace = "ehos-env-#{environment}"

    evicted? =
      Enum.find_value(1..60, fn attempt ->
        if attempt > 1, do: Process.sleep(5_000)
        Enum.any?(evicted(), &match?({^namespace, "scratch-" <> _, _}, &1)) || nil
      end)

    # What the scratch workload was doing instead, read before the module's clean-up removes it.
    if !evicted?, do: flunk("scratch was not evicted within 300 s:\n" <> state(environment))

    assert [{^namespace, "scratch-" <> _, message} | _] =
             Enum.filter(evicted(), &(elem(&1, 0) == namespace))

    assert message =~ ~s|Usage of EmptyDir volume "init-tmp" exceeds the limit "512Mi"|

    # Nothing else in the cluster was evicted: not the application beside it, not EHOS. An earlier
    # run's environment, still being removed, may evict its own scratch pods meanwhile.
    assert Enum.reject(evicted() -- before, fn {in_namespace, pod, _message} ->
             String.starts_with?(pod, "scratch-") and
               String.starts_with?(in_namespace, "ehos-env-cluster-test-scratch-")
           end) == []

    assert [%{"metadata" => %{"name" => ^neighbour}, "status" => status}] =
             workload_pods(environment, "ledger")

    assert status["phase"] == "Running"
    assert Enum.all?(status["containerStatuses"], &(&1["restartCount"] == 0))
  end
end
