defmodule Ehos.Cluster.DeploymentStatusTest do
  # D-65, on the local cluster: the governance plane's poller moves a deployment from what the
  # operator reports. A deployment whose writer died after the decision is written by the poller,
  # becomes active once its pods run its digest, and stays active when the next deployment's
  # rollout stalls, which ends failed while the previous copy answers.
  #
  # ehos-ledger's image (first_deployment_test.exs) in an environment `moves-<run>`, ephemeral and of no
  # application, served by `trial`, through the functions the console calls, in the governance pod
  # (test/support/cluster/deployments.exs). How a deployment moves is the same in production, where
  # only a promotion deploys (D-105). The stalled deployment's manifest is ledger's with a
  # readiness path that never answers. Each run makes `moves-<run>` and removes it when it is done,
  # which takes it down whole (D-133); one a dead run left expires.
  #
  # Not async: the image is pulled and migrated, and one rollout waits out its progress deadline.
  use Ehos.ClusterCase, async: false, tier: :cluster_failover

  @moduletag timeout: :timer.minutes(20)

  @image "ghcr.io/empoweredhouse/ehos-ledger@sha256:a31af83691f19fb994c49bc1f5a6460fc6e735dd2b63e1ed6048fba91046ad89"
  @manifest "test/support/fixtures/manifests/ledger.v2.json"
  @script "test/support/cluster/deployments.exs"

  # The poller writes a pending deployment's objects once it is 30 s old, on a pass every 5 s.
  @written_within 45

  setup_all do
    require_pull_credential!(@image)
    manifest = File.read!(@manifest)

    run =
      (System.system_time(:second) - 1_790_000_000) |> Integer.to_string(36) |> String.downcase()

    environment = "moves-#{run}"
    on_exit(fn -> remove_environment(environment) end)

    deploy = fn bindings ->
      governance_eval!(
        @script,
        "DEPLOYMENTS",
        Keyword.merge([environment: environment, image: @image], bindings)
      )
    end

    abandoned = deploy.(action: "abandon", manifest: manifest)
    assert abandoned["state"] == "pending"

    # The spec as the poll saw the poller write it: the next deployment below writes its own.
    {written_in, written} =
      seconds_until("the poller did not write #{abandoned["id"]}'s object", @written_within, fn ->
        written = spec(environment)
        if written["deployment"] == abandoned["id"], do: written
      end)

    # The pull, the migration and the rollout, when an earlier run left no copy of the image.
    await_deployment(abandoned, "active", 480)

    stalling = deploy.(action: "deploy", manifest: never_ready(manifest))

    %{
      host: "ledger.#{environment}.ehos.localhost",
      abandoned: abandoned,
      written_in: written_in,
      written: written,
      stalling: stalling
    }
  end

  @tag evidence: "D-65"
  test "a deployment whose writer died after the decision is written by the poller, within #{@written_within} s",
       %{abandoned: abandoned, written_in: written_in, written: written} do
    assert written_in <= @written_within
    assert written["image"] == @image
    assert written["deployment"] == abandoned["id"]
  end

  @tag evidence: "D-65"
  test "a deployment whose rollout stalls ends failed, and the one before it stays active, its copy answering",
       %{host: host, abandoned: abandoned, stalling: stalling} do
    assert stalling["state"] == "activating"

    # The deadline is three minutes, and the operator's pass and the poller's come after it.
    failed =
      Enum.find_value(1..90, fn attempt ->
        if attempt > 1, do: Process.sleep(5_000)
        assert {:ok, %Req.Response{status: status}} = call(host)
        assert status < 500, "#{host} answered #{status} while the stalled spec rolled out"
        state = deployment_states([stalling])[stalling["id"]]
        if state["state"] == "failed", do: state
      end)

    assert failed, "#{stalling["id"]} did not end failed"
    assert failed["failure"] =~ "ProgressDeadlineExceeded"
    assert deployment_states([abandoned])[abandoned["id"]]["state"] == "active"

    assert {:ok, %Req.Response{status: answered}} = call(host)
    assert answered < 500
  end

  # ledger's manifest, with a readiness path its server does not answer, so its rollout stalls.
  defp never_ready(manifest) do
    manifest
    |> Jason.decode!()
    |> put_in(["health", "ready"], "/health/never-ready")
    |> Jason.encode!()
  end

  # The spec of ledger's object in `environment`, or none while it is not there.
  defp spec(environment) do
    case kubectl([
           "-n",
           namespace(),
           "get",
           "ehosdeployment",
           "ledger-#{environment}",
           "-o",
           "json"
         ]) do
      {output, 0} -> output |> json() |> Map.get("spec", %{})
      {_output, _status} -> %{}
    end
  end

  defp json(output) do
    # kubectl merges its warnings into the output: the object starts at the first brace.
    {start, _length} = :binary.match(output, "{")
    output |> binary_part(start, byte_size(output) - start) |> Jason.decode!()
  end

  # The seconds until `fun` returns something, polled every half second, and what it returned;
  # failing past `bound`.
  defp seconds_until(what, bound, fun) do
    started = System.monotonic_time(:millisecond)

    Enum.find_value(1..(bound * 2), fn attempt ->
      if attempt > 1, do: Process.sleep(500)
      if found = fun.(), do: {(System.monotonic_time(:millisecond) - started) / 1000, found}
    end) || flunk("#{what} within #{bound} s")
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
