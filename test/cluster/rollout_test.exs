defmodule Ehos.Cluster.RolloutTest do
  # D-53, D-55, D-65, on the local cluster: the operator reports a rollout through its object's
  # status, undoes a `kubectl` edit of what it made, puts the last available spec back when a
  # rollout stalls, and scales a first deployment that stalls to zero.
  #
  # Three copies of ehos-ledger's image (first_deployment_test.exs) in one environment, written as
  # the governance plane writes them: `kept` and `rolls` with a database each, `stuck` without one,
  # which ledger refuses to start without. ehos-ledger's name in EHOS is not checked by the image,
  # which reads only what it is given (D-56).
  #
  # Not async: three copies pull, migrate and roll out, and one waits out a progress deadline.
  use Ehos.ClusterCase, async: false

  @moduletag timeout: :timer.minutes(15)

  @image "ghcr.io/empoweredhouse/ehos-ledger@sha256:a31af83691f19fb994c49bc1f5a6460fc6e735dd2b63e1ed6048fba91046ad89"
  @digest "sha256:a31af83691f19fb994c49bc1f5a6460fc6e735dd2b63e1ed6048fba91046ad89"

  # A kubectl edit is undone within this, measured from the edit: the watch reconciles the owner
  # at once, where the periodic pass alone could take 30 seconds and more.
  @undone_within 25

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-rollout-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    environment = "cluster-test-ro-#{System.unique_integer([:positive])}"
    ns = "ehos-env-#{environment}"
    governance = service_account("governance")

    kubectl!([
      "--as",
      governance,
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(environment(environment), dir)
    ])

    apps = %{
      kept: spec("kept", environment, data: true),
      rolls: spec("rolls", environment, data: true),
      stuck: spec("stuck", environment, data: false)
    }

    on_exit(fn ->
      for {_key, spec} <- apps do
        kubectl(["-n", namespace(), "delete", "ehosdeployment", name(spec), "--wait=false"])
      end

      kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])
      for {_key, spec} <- apps, spec["data"], do: drop_binding_data(spec["data"]["schema"])
      File.rm_rf!(dir)
    end)

    await("#{ns} has no pull credential", 120, fn ->
      match?({_output, 0}, kubectl(["-n", ns, "get", "secret", "ehos-pull"]))
    end)

    for {_key, spec} <- apps, do: write_deployment(spec, dir)

    for key <- [:kept, :rolls] do
      await("#{key} did not become available", 420, fn ->
        condition(status(apps[key]), "Available")["status"] == "True"
      end)
    end

    %{apps: apps, env_namespace: ns, environment: environment, dir: dir}
  end

  defp spec(application, environment, data: data?) do
    spec = %{
      "application" => application,
      "environment" => environment,
      "deployment" => "#{application}-1",
      "image" => @image,
      "serves" => [%{"name" => "web", "port" => 4000, "public" => true}],
      "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"}
    }

    if data?,
      do:
        Map.merge(spec, %{
          "migrate" => ["/app/bin/migrate"],
          "data" => %{
            "resource" => "shared",
            "schema" => "ehos_#{application}_#{String.replace(environment, "-", "_")}"
          }
        }),
      else: spec
  end

  defp name(spec), do: "#{spec["application"]}-#{spec["environment"]}"

  defp write_deployment(spec, dir) do
    manifest = %{
      "apiVersion" => "#{Ehos.Cluster.group()}/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{"name" => name(spec)},
      "spec" => spec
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

  defp object(spec),
    do: json!(["-n", namespace(), "get", "ehosdeployment", name(spec), "-o", "json"])

  defp status(spec), do: object(spec)["status"] || %{}

  defp condition(status, type),
    do: Enum.find(status["conditions"] || [], %{}, &(&1["type"] == type))

  # The pods of an application's workload that are not finished, and not going.
  defp pods(ns, application) do
    selector =
      "ehos.empowered.house/application=#{application},app.kubernetes.io/component=workload"

    for pod <- json!(["-n", ns, "get", "pods", "-l", selector, "-o", "json"])["items"],
        pod["status"]["phase"] not in ["Succeeded", "Failed"],
        is_nil(pod["metadata"]["deletionTimestamp"]),
        do: pod
  end

  # Every container started and ready; a pod with no status yet is not.
  defp serving?(pod),
    do: Enum.all?(pod["status"]["containerStatuses"] || [%{}], &(&1["ready"] == true))

  defp json!(args) do
    output = kubectl!(args)
    # kubectl merges its warnings into the output: the object starts at the first brace.
    {start, _length} = :binary.match(output, "{")
    output |> binary_part(start, byte_size(output) - start) |> Jason.decode!()
  end

  defp workload(ns, spec),
    do: json!(["-n", ns, "get", "deployment", spec["application"], "-o", "json"])

  # Seconds until `fun` holds, polled every half second, failing past `bound`.
  defp seconds_until(what, bound, fun) do
    started = System.monotonic_time(:millisecond)

    Enum.find_value(1..(bound * 2), fn attempt ->
      if attempt > 1, do: Process.sleep(500)
      if fun.(), do: (System.monotonic_time(:millisecond) - started) / 1000
    end) || flunk("#{what} within #{bound} s")
  end

  @tag evidence: "D-65"
  test "the status says the rollout is available, with the digest, the decision and the spec kept",
       %{apps: %{kept: spec}} do
    status = status(spec)

    assert %{"status" => "True", "reason" => "Available"} = condition(status, "Available")
    assert %{"status" => "True"} = condition(status, "Progressing")
    assert status["image"] == @digest
    assert status["deployment"] == "kept-1"
    assert status["lastAvailable"] == spec
  end

  # D-143 (#1039): its environment is ephemeral, so its pod gives way to EHOS's and production's.
  @tag evidence: "D-143"
  test "a workload's pod runs as its environment's PriorityClass", %{
    apps: %{kept: spec},
    env_namespace: ns
  } do
    assert [pod | _] = pods(ns, spec["application"])
    assert pod["spec"]["priorityClassName"] == "ehos-ephemeral"
    assert pod["spec"]["priority"] == -1000
    assert pod["spec"]["preemptionPolicy"] == "Never"
  end

  @tag evidence: "D-55"
  test "a kubectl edit of the Deployment, a Service, the route or the network rule is undone",
       %{apps: %{kept: spec}, env_namespace: ns, environment: environment} do
    app = spec["application"]

    kubectl!(["-n", ns, "scale", "deployment", app, "--replicas=3"])

    seconds_until("the Deployment's replicas were not put back", @undone_within, fn ->
      workload(ns, spec)["spec"]["replicas"] == 1
    end)

    # The two pods the scale made are gone before this test ends, so no test after it lists them
    # (CI run 36932097363: the killed-pod test picked one, already deleted). ExUnit sets no order
    # within a module, so the killed-pod test filters them out as well.
    await("kept did not come back to one pod", 120, fn -> length(pods(ns, app)) == 1 end)

    kubectl!([
      "-n",
      ns,
      "patch",
      "service",
      app,
      "--type=merge",
      "-p",
      ~s|{"spec":{"selector":{"app.kubernetes.io/component":"tampered"}}}|
    ])

    seconds_until("the Service's selector was not put back", @undone_within, fn ->
      json!(["-n", ns, "get", "service", app, "-o", "json"])["spec"]["selector"][
        "app.kubernetes.io/component"
      ] == "workload"
    end)

    # D-117: the route is in ehos-addresses, under a name the operator gives it (#828).
    route =
      kubectl!([
        "-n",
        "ehos-addresses",
        "get",
        "ingress",
        "-l",
        "ehos.empowered.house/environment=#{environment},ehos.empowered.house/application=#{app}",
        "-o",
        "jsonpath={.items[0].metadata.name}"
      ])
      |> String.split("\n", trim: true)
      |> List.last()

    for {namespace, kind, name} <- [
          {"ehos-addresses", "ingress", route},
          {ns, "networkpolicy", "ehos-ingress-" <> app}
        ] do
      kubectl!(["-n", namespace, "delete", kind, name])

      seconds_until("the #{kind} #{name} was not made again", @undone_within, fn ->
        match?({_output, 0}, kubectl(["-n", namespace, "get", kind, name]))
      end)
    end
  end

  @tag evidence: "D-55"
  test "a killed pod returns, and the rollout is available again", %{
    apps: %{kept: spec},
    env_namespace: ns
  } do
    pod = await("no pod of kept serves", 60, fn -> Enum.find(pods(ns, "kept"), &serving?/1) end)
    kubectl!(["-n", ns, "delete", "pod", pod["metadata"]["name"], "--wait=false"])

    await("no pod of kept serves again", 180, fn ->
      condition(status(spec), "Available")["status"] == "True" and
        Enum.any?(
          pods(ns, "kept"),
          &(&1["metadata"]["name"] != pod["metadata"]["name"] and serving?(&1))
        )
    end)
  end

  @tag evidence: "D-53"
  test "a rollout that never becomes ready stalls, and the last available spec serves throughout",
       %{apps: %{rolls: spec}, env_namespace: ns, environment: environment, dir: dir} do
    never = %{spec | "deployment" => "rolls-2"} |> put_in(["health", "ready"], "/never-ready")
    write_deployment(never, dir)
    generation = object(never)["metadata"]["generation"]
    host = "rolls.#{environment}.ehos.localhost"

    # Until the deadline passes, and after, the previous copy answers at the address.
    stalled =
      Enum.find_value(1..90, fn attempt ->
        if attempt > 1, do: Process.sleep(5_000)
        assert {:ok, %Req.Response{status: status}} = call(host)
        assert status < 500, "#{host} answered #{status} while the new spec rolled out"
        status(never)["stalled"] == generation
      end)

    assert stalled, "the rollout of generation #{generation} was not reported stalled"

    status = status(never)

    assert %{"status" => "False", "reason" => "ProgressDeadlineExceeded"} =
             condition(status, "Progressing")

    assert status["deployment"] == "rolls-2"
    assert status["lastAvailable"] == spec

    await("the previous spec was not put back", 120, fn ->
      [app] = workload(ns, spec)["spec"]["template"]["spec"]["containers"]

      app["readinessProbe"]["httpGet"]["path"] == "/health/ready" and
        condition(status(never), "Available")["reason"] == "Restored"
    end)

    assert {:ok, %Req.Response{status: answered}} = call(host)
    assert answered < 500
  end

  @tag evidence: "D-53"
  test "a first deployment that stalls is scaled to zero", %{
    apps: %{stuck: spec},
    env_namespace: ns
  } do
    await("stuck was not scaled to zero", 420, fn ->
      status(spec)["stalled"] == 1 and workload(ns, spec)["spec"]["replicas"] == 0
    end)

    assert %{"reason" => "ScaledToZero"} = condition(status(spec), "Available")

    assert %{"status" => "False", "reason" => "ProgressDeadlineExceeded"} =
             condition(status(spec), "Progressing")
  end

  # A GET at the application's address, through the cluster's ingress, verified against its CA.
  defp call(host) do
    Req.get("https://127.0.0.1:#{cluster().https_port}/",
      headers: [host: host],
      connect_options: [hostname: host, transport_opts: [cacertfile: ca_file()]],
      retry: false,
      receive_timeout: 10_000
    )
  end
end
