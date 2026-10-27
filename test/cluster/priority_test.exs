defmodule Ehos.Cluster.PriorityTest do
  # D-143 (#1039) on the local cluster: every pod EHOS's chart runs, its databases' included, runs
  # as `ehos-platform`, above every workload, so the scheduler places it first when the node runs
  # short. A workload's own class is held in test/cluster/rollout_test.exs.
  use Ehos.ClusterCase, async: true

  @moduletag evidence: "D-143"

  test "every pod of EHOS's, in ehos-system and ehos-data, runs as ehos-platform" do
    for ns <- [namespace(), "ehos-data"] do
      output = kubectl!(["-n", ns, "get", "pods", "-o", "json"])
      # kubectl merges its warnings into the output: the object starts at the first brace.
      {start, _length} = :binary.match(output, "{")
      pods = output |> binary_part(start, byte_size(output) - start) |> Jason.decode!()

      running =
        for pod <- pods["items"], pod["status"]["phase"] not in ["Succeeded", "Failed"], do: pod

      assert running != [], "#{ns} runs no pod"

      for pod <- running do
        assert {pod["metadata"]["name"], pod["spec"]["priorityClassName"],
                pod["spec"]["priority"]} ==
                 {pod["metadata"]["name"], "ehos-platform", 1_000_000}
      end
    end
  end
end
