defmodule Ehos.Cluster.AlertsTest do
  # D-263 (#2840): a server of the governance plane finds that an earlier one ended outside an
  # upgrade, by the rows they write, and says so in its log; a rollout is not such an end. The
  # connections the ingress controller refused are counted in ingress_bounds_test.exs.
  #
  # In the load tier, whose shard runs on a cluster of its own, and not async: it stops the
  # governance plane twice, which every other test needs.
  use Ehos.ClusterCase, async: false, tier: :cluster_load

  @moduletag evidence: "D-263"
  @moduletag timeout: :timer.minutes(15)

  @governance ["-n", "ehos-system", "deployment/ehos-governance"]
  @label "app.kubernetes.io/component=governance"
  @script "test/support/cluster/alerts.exs"

  setup do
    kubectl!(["rollout", "status", "--timeout=5m" | @governance])
    %{since: DateTime.utc_now() |> DateTime.to_iso8601()}
  end

  test "a rollout is not told, and a server that ends by itself is", %{since: since} do
    [old] = pods()
    kubectl!(["rollout", "restart" | @governance])
    kubectl!(["rollout", "status", "--timeout=5m" | @governance])

    await("#{old} was not replaced", 120, fn -> match?([pod] when pod != old, pods()) end)
    [pod] = pods()

    await("the new server did not write its row", 60, fn ->
      Enum.any?(servers(since), &(&1["pod"] == pod))
    end)

    # The old server wrote that it was asked to stop, so nobody looks for it.
    assert %{"stopped" => true, "ended" => false} =
             Enum.find(servers(since), &(&1["pod"] == old))

    # SIGUSR1 ends the Erlang VM at once, with no stop of the application, and the kubelet starts
    # the container again in the same pod.
    kubectl(["-n", "ehos-system", "exec", pod, "--", "bash", "-c", "kill -USR1 1"])

    await("no server told of the end of #{pod}", 240, fn ->
      ["-n", "ehos-system", "logs", pod, "--since-time=#{since}"]
      |> kubectl_stdout()
      |> elem(0)
      |> String.contains?("stopped outside an upgrade at about")
    end)

    assert [%{"ended" => true}, %{"ended" => false}] =
             Enum.filter(servers(since), &(&1["pod"] == pod))

    assert %{"ended" => false} = Enum.find(servers(since), &(&1["pod"] == old))
  end

  defp servers(since), do: governance_eval!(@script, "ALERTS", since: since)["servers"]

  # The pods that run and are not being removed.
  defp pods do
    ["-n", "ehos-system", "get", "pods", "-l", @label, "-o", "json"]
    |> kubectl_stdout!()
    |> Jason.decode!()
    |> Map.fetch!("items")
    |> Enum.reject(& &1["metadata"]["deletionTimestamp"])
    |> Enum.map(& &1["metadata"]["name"])
  end
end
