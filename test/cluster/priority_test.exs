defmodule Ehos.Cluster.PriorityTest do
  # D-143 (#1039) on the local cluster: every pod EHOS's chart runs comes above every workload, so
  # the scheduler places it first when the node runs short. Every database it keeps names
  # `ehos-platform`; every other pod `ehos-platform-waits`, of the same value, which evicts no
  # workload's pod to start (D-271, #3081). A workload's own class is held in
  # test/cluster/rollout_test.exs.
  #
  # Async: the only pods the other async tests start in ehos-system are Ehos.ClusterCase.probe/6's,
  # with no class, which this test leaves out by the name probe/6 gives them. Their labels are the
  # caller's, often none, so a label cannot tell them. Every other pod there is the chart's.
  use Ehos.ClusterCase, async: true

  @moduletag evidence: "D-143"

  # A database's instances take the class at their next restart, which CloudNativePG does not make
  # for it, and CI's cluster is upgraded from the last release: its Cluster is held instead.
  test "every pod of EHOS's runs as ehos-platform-waits, and every database it keeps names ehos-platform" do
    for {ns, name} <- [
          {namespace(), "ehos-governance-db"},
          {"ehos-data", "shared"},
          {"ehos-data", "trial"}
        ] do
      assert kubectl!([
               "-n",
               ns,
               "get",
               "cluster",
               name,
               "-o",
               "jsonpath={.spec.priorityClassName}"
             ])
             |> String.split("\n", trim: true)
             |> List.last() == "ehos-platform"
    end

    ns = namespace()
    output = kubectl!(["-n", ns, "get", "pods", "-o", "json"])
    # kubectl merges its warnings into the output: the object starts at the first brace.
    {start, _length} = :binary.match(output, "{")
    pods = output |> binary_part(start, byte_size(output) - start) |> Jason.decode!()

    # A pod being deleted is left out: Ehos.Cluster.TelemetryTest's writer, for one, which it makes
    # in ehos-system with no class and deletes without waiting, can still be terminating here.
    running =
      for pod <- pods["items"],
          pod["status"]["phase"] not in ["Succeeded", "Failed"],
          pod["metadata"]["deletionTimestamp"] == nil,
          not Map.has_key?(pod["metadata"]["labels"] || %{}, "cnpg.io/cluster"),
          not probe?(pod),
          do: pod

    assert running != [], "#{ns} runs no pod"

    assert kubectl!([
             "get",
             "priorityclass",
             "ehos-platform-waits",
             "-o",
             "jsonpath={.value} {.preemptionPolicy}"
           ])
           |> String.split("\n", trim: true)
           |> List.last() == "1000000 Never"

    for pod <- running do
      assert {pod["metadata"]["name"], pod["spec"]["priorityClassName"], pod["spec"]["priority"]} ==
               {pod["metadata"]["name"], "ehos-platform-waits", 1_000_000}
    end
  end

  # A pod Ehos.ClusterCase.probe/6 made: `probe-` and a unique integer, a name no Deployment or
  # StatefulSet of the chart gives, since theirs are `ehos-` and a suffix of letters and digits.
  defp probe?(pod), do: pod["metadata"]["name"] =~ ~r/^probe-\d+$/
end
