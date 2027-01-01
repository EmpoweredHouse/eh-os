defmodule Ehos.Cluster.PriorityTest do
  # D-143 (#1039) on the local cluster: every pod EHOS's chart runs comes above every workload, so
  # the scheduler places it first when the node runs short. A pod made in a rolling update, beside
  # the pod it replaces, names `ehos-platform-waits`, just below, which evicts no workload's pod to
  # start; every other pod, and every database it keeps, `ehos-platform` (D-271, #3081). A
  # workload's own class is held in test/cluster/rollout_test.exs.
  #
  # Async: the only pods the other async tests start in ehos-system are Ehos.ClusterCase.probe/6's,
  # with no class, which this test leaves out by the name probe/6 gives them. Their labels are the
  # caller's, often none, so a label cannot tell them. Every other pod there is the chart's.
  use Ehos.ClusterCase, async: true

  @moduletag evidence: "D-143"

  # A database's instances take the class at their next restart, which CloudNativePG does not make
  # for it, and CI's cluster is upgraded from the last release: its Cluster is held instead.
  test "a rolling pod of EHOS's waits for room, every other pod and database runs as ehos-platform" do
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
           |> List.last() == "999999 Never"

    rolling = rolling_deployments(ns)

    for pod <- running do
      expected =
        if deployment(pod) in rolling,
          do: {"ehos-platform-waits", 999_999},
          else: {"ehos-platform", 1_000_000}

      assert {pod["metadata"]["name"], pod["spec"]["priorityClassName"], pod["spec"]["priority"]} ==
               Tuple.insert_at(expected, 0, pod["metadata"]["name"])
    end
  end

  # The names of the Deployments in `ns` that roll their pods.
  defp rolling_deployments(ns) do
    output = kubectl_stdout!(["-n", ns, "get", "deployments", "-o", "json"])

    for item <- Jason.decode!(output)["items"],
        get_in(item, ["spec", "strategy", "type"]) != "Recreate",
        do: item["metadata"]["name"]
  end

  # The Deployment a pod's ReplicaSet belongs to: the ReplicaSet's name without its hash.
  defp deployment(pod) do
    case pod["metadata"]["ownerReferences"] do
      [%{"kind" => "ReplicaSet", "name" => name} | _] ->
        String.replace_suffix(name, "-" <> pod["metadata"]["labels"]["pod-template-hash"], "")

      _other ->
        nil
    end
  end

  # A pod Ehos.ClusterCase.probe/6 made: `probe-` and a unique integer, a name no Deployment or
  # StatefulSet of the chart gives, since theirs are `ehos-` and a suffix of letters and digits.
  defp probe?(pod), do: pod["metadata"]["name"] =~ ~r/^probe-\d+$/
end
