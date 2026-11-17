defmodule Ehos.Cluster.RolloutStallTest do
  # D-53, on the local cluster: when a rollout stalls, the operator puts the last available spec
  # back, and the previous copy serves throughout; a first deployment that stalls is scaled to zero.
  #
  # Two copies of ehos-ledger's image (first_deployment_test.exs) in an environment of their own,
  # written as the governance plane writes them: `rolls` with a database, and `stuck` without one,
  # which ledger refuses to start without. ehos-ledger's name in EHOS is not checked by the image,
  # which reads only what it is given (D-56).
  #
  # In the tier `cluster_failover` (D-183): each test waits out a Deployment's progress deadline.
  # Split from rollout_test.exs, which keeps the core of D-55 and D-65.
  #
  # Not async: two copies pull and roll out, and the stalled one is called at its address
  # throughout, which other modules' work beside it would slow.
  use Ehos.ClusterCase, async: false, tier: :cluster_failover

  @moduletag timeout: :timer.minutes(15)

  @image "ghcr.io/empoweredhouse/ehos-ledger@sha256:a31af83691f19fb994c49bc1f5a6460fc6e735dd2b63e1ed6048fba91046ad89"

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-rollout-stall-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    environment = "cluster-test-rs-#{System.unique_integer([:positive])}"
    ns = "ehos-env-#{environment}"

    kubectl!([
      "--as",
      service_account("governance"),
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(environment(environment), dir)
    ])

    apps = %{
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

    await("rolls did not become available", 420, fn ->
      condition(status(apps.rolls), "Available")["status"] == "True"
    end)

    %{apps: apps, env_namespace: ns, environment: environment, dir: dir}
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

  defp json!(args) do
    output = kubectl!(args)
    # kubectl merges its warnings into the output: the object starts at the first brace.
    {start, _length} = :binary.match(output, "{")
    output |> binary_part(start, byte_size(output) - start) |> Jason.decode!()
  end

  defp workload(ns, spec),
    do: json!(["-n", ns, "get", "deployment", spec["application"], "-o", "json"])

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
