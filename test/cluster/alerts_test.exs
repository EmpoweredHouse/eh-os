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

    pod =
      awaited(since, fn ->
        case pods() do
          [pod] when pod != old -> pod
          _pods -> nil
        end
      end)

    awaited(since, fn -> Enum.any?(servers(since), &(&1["pod"] == pod)) end)

    # The old server writes that it was asked to stop, so nobody looks for it. The rollout is over
    # before that: the pod's preStop holds the stop back for 5 seconds.
    stopped =
      awaited(since, fn -> Enum.find(servers(since), &(&1["pod"] == old and &1["stopped"])) end)

    assert %{"ended" => false} = stopped

    # SIGUSR1 ends the Erlang VM at once, with no stop of the application, and the kubelet starts
    # the container again in the same pod.
    kubectl(["-n", "ehos-system", "exec", pod, "--", "bash", "-c", "kill -USR1 1"])

    awaited(since, fn ->
      String.contains?(log(pod, since), "stopped outside an upgrade at about")
    end)

    assert [%{"ended" => true}, %{"ended" => false}] =
             Enum.filter(servers(since), &(&1["pod"] == pod))

    assert %{"ended" => false} = Enum.find(servers(since), &(&1["pod"] == old))
  end

  # Polls for 4 minutes of the clock, since a read of the rows starts a VM in the pod. A failure says
  # the servers' rows, the pods and the end of their logs.
  defp awaited(since, fun, deadline \\ nil) do
    deadline = deadline || System.monotonic_time(:second) + 240

    cond do
      found = fun.() ->
        found

      System.monotonic_time(:second) < deadline ->
        Process.sleep(1_000)
        awaited(since, fun, deadline)

      true ->
        logs = Enum.map_join(pods(), "\n", &(&1 <> ":\n" <> log(&1, since, 40)))

        flunk(
          redacted(
            "not within 4 minutes; the servers: #{read(since)}\nthe pods:\n#{statuses()}\n#{logs}"
          )
        )
    end
  end

  # The pod may be the one that does not run, and then its logs say more.
  defp read(since) do
    inspect(servers(since))
  rescue
    error in ExUnit.AssertionError -> "not read: " <> error.message
  end

  defp log(pod, since, tail \\ -1) do
    ["-n", "ehos-system", "logs", pod, "--since-time=#{since}", "--tail=#{tail}"]
    |> kubectl_stdout()
    |> elem(0)
  end

  defp servers(since), do: governance_eval!(@script, "ALERTS", since: since)["servers"]

  # Each pod's conditions, and its containers' states with the last one's end.
  defp statuses do
    path =
      ~S({range .items[*]}{.metadata.name}{"\n"}{.status.conditions}{"\n"}) <>
        ~S({range .status.containerStatuses[*]}{.name} {.state} last: {.lastState}{"\n"}{end}{end})

    ["-n", "ehos-system", "get", "pods", "-l", @label, "-o", "jsonpath=" <> path]
    |> kubectl_stdout()
    |> elem(0)
  end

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
