defmodule Ehos.Cluster.RolloutRoomTest do
  # D-271 (#3081): a rollout of EHOS's pods evicts no workload's pod. On 31 December 2026, every
  # Deployment of EHOS's added a pod at once, the extra pods asked for 353m of CPU with 228m free,
  # and EHOS's pods preempted an application's, which answered 502 for about 4 minutes. Now EHOS's
  # pods run as `ehos-platform-waits`, which preempts nothing: on a full node a new pod of EHOS's
  # waits for room while its old pod serves.
  #
  # The test fills the node with a pod at a workload's priority, 0, so that half the room the
  # rollout's extra pods take is left. It restarts every rolling Deployment of the chart at once, as
  # an upgrade replaces their pods, and holds that a new pod of EHOS's waits, that every Deployment
  # keeps a pod ready, and that the scheduler preempts nothing. It then removes the filling pod, and
  # holds that the rollout ends.
  #
  # What it does not cover: an upgrade between two releases (the migrations, the hooks, the
  # operator's pods in the environments that start again after it), a node of 2 CPUs, the pods of
  # the databases, which keep the class that preempts, and an application's answers over HTTP. It
  # holds the cause of #3081's outage, the preemption.
  #
  # In the load tier, whose shard runs on a cluster of its own, and not async: it restarts the
  # governance plane, which every other test needs, and fills the node.
  use Ehos.ClusterCase, async: false, tier: :cluster_load

  @moduletag evidence: "D-271"
  @moduletag :tmp_dir
  @moduletag timeout: :timer.minutes(15)

  @namespaces ["ehos-system", "ehos-data"]

  setup do
    ns = "ehos-rollout-room-#{System.unique_integer([:positive])}"
    kubectl!(["create", "namespace", ns])

    deployments = rolling_deployments()

    on_exit(fn ->
      # The filling pod first, at once, so that the next test does not find the node full, then
      # the rollouts this test started, also after a failure.
      kubectl(["-n", ns, "delete", "pod", "filler", "--grace-period=0", "--ignore-not-found"])
      kubectl(["delete", "namespace", ns, "--wait=false"])

      for {dns, name} <- Map.keys(deployments),
          do: kubectl(["-n", dns, "rollout", "status", "--timeout=5m", "deployment/#{name}"])
    end)

    for {dns, name} <- Map.keys(deployments), do: rolled_out!(dns, name)

    %{ns: ns, deployments: deployments}
  end

  test "on a full node a rollout of EHOS's pods waits for room and evicts no workload's pod",
       %{ns: ns, deployments: deployments, tmp_dir: dir} do
    room = room(deployments)
    assert room > 1, "the chart's rollout takes no room, so the test shows nothing"

    left = div(room, 2)
    node = governance_node()

    # A pod that is still terminating holds its room only until it is gone, and would leave more
    # free than the test means to.
    await_or_flunk(
      "pods on #{node} were still terminating",
      120,
      fn -> terminating(node) == [] end,
      deployments
    )

    filler = filler!(ns, node, free(node) - left, dir)
    since = DateTime.utc_now()

    for {dns, name} <- Map.keys(deployments),
        do: kubectl!(["-n", dns, "rollout", "restart", "deployment/#{name}"])

    await_or_flunk(
      "no new pod of EHOS's waited for room, with #{left}m of the #{room}m the rollout takes free",
      120,
      fn ->
        each_ready!(deployments)
        waiting(deployments) != []
      end,
      deployments
    )

    assert preemptions(since) == [], state(deployments)

    pod = pod(ns, filler.name)

    assert {pod["metadata"]["uid"], pod["status"]["phase"], pod["metadata"]["deletionTimestamp"]} ==
             {filler.uid, "Running", nil}

    kubectl!(["-n", ns, "delete", "pod", filler.name, "--grace-period=0"])

    await_or_flunk(
      "the rollout did not end once the room was back",
      300,
      fn ->
        each_ready!(deployments)
        Enum.all?(Map.keys(deployments), &rolled?/1)
      end,
      deployments
    )

    assert preemptions(since) == [], state(deployments)
  end

  # Every Deployment of the chart that rolls its pods, by namespace and name, with its replicas, the
  # pods its rolling update adds, and the CPU one pod requests in millicores.
  defp rolling_deployments do
    for dns <- @namespaces,
        item <- json!(["-n", dns, "get", "deployments", "-l", "app.kubernetes.io/part-of=ehos"]),
        strategy = item["spec"]["strategy"] || %{},
        strategy["type"] != "Recreate",
        into: %{} do
      replicas = item["spec"]["replicas"]
      update = strategy["rollingUpdate"] || %{}

      {{dns, item["metadata"]["name"]},
       %{
         replicas: replicas,
         surge: surge(Map.get(update, "maxSurge", "25%"), replicas),
         cpu: pod_cpu(item["spec"]["template"]["spec"])
       }}
    end
  end

  # The CPU the extra pods of a rollout request, in millicores.
  defp room(deployments) do
    deployments |> Map.values() |> Enum.map(&(&1.surge * &1.cpu)) |> Enum.sum()
  end

  # The new pods of the restarted Deployments that the scheduler could not place yet.
  defp waiting(deployments) do
    for {dns, _name} <- Map.keys(deployments) |> Enum.uniq_by(&elem(&1, 0)),
        pod <- json!(["-n", dns, "get", "pods", "--field-selector", "status.phase=Pending"]),
        Map.has_key?(deployments, {dns, deployment(pod)}),
        Enum.any?(
          pod["status"]["conditions"] || [],
          &(&1["type"] == "PodScheduled" and &1["reason"] == "Unschedulable")
        ),
        do: pod["metadata"]["name"]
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

  # Fails the test when a restarted Deployment has no pod ready: each part keeps serving.
  defp each_ready!(deployments) do
    for {dns, name} <- Map.keys(deployments) do
      available =
        json!(["-n", dns, "get", "deployment", name])["status"]["availableReplicas"] || 0

      assert available >= 1, "#{dns}/#{name} has no pod ready:\n#{state(deployments)}"
    end

    :ok
  end

  # Whether a Deployment's rollout has ended: every pod of the new template, and ready.
  defp rolled?({dns, name}) do
    deployment = json!(["-n", dns, "get", "deployment", name])
    status = deployment["status"]
    replicas = deployment["spec"]["replicas"]

    status["observedGeneration"] >= deployment["metadata"]["generation"] and
      status["updatedReplicas"] == replicas and status["availableReplicas"] == replicas and
      status["replicas"] == replicas
  end

  defp terminating(node) do
    for pod <- json!(["get", "pods", "-A", "--field-selector", "spec.nodeName=#{node}"]),
        pod["metadata"]["deletionTimestamp"] != nil,
        do: pod["metadata"]["name"]
  end

  # What a failure prints: the pods that wait, the node's requests, and the scheduler's events.
  defp state(deployments) do
    pending =
      for {dns, _name} <- Map.keys(deployments) |> Enum.uniq_by(&elem(&1, 0)),
          do: kubectl(["-n", dns, "get", "pods", "-o", "wide"]) |> elem(0)

    events =
      kubectl([
        "get",
        "events",
        "-A",
        "--field-selector",
        "reason!=Pulled,reason!=Created,reason!=Started",
        "--sort-by=.lastTimestamp"
      ])
      |> elem(0)
      |> long_lines_out()
      |> String.split("\n")
      |> Enum.filter(&(&1 =~ ~r/FailedScheduling|Preempted|Killing/))
      |> Enum.take(-40)

    allocated = kubectl(["describe", "node", governance_node()]) |> elem(0)

    allocated =
      case String.split(allocated, "Allocated resources:") do
        [_before, after_] -> after_ |> String.split("Events:") |> hd()
        _other -> allocated
      end

    Enum.join(
      ["preempted:" | preemptions(DateTime.from_unix!(0))] ++
        ["pods:" | pending] ++
        ["events:" | events] ++
        ["allocated:", allocated, "deployments:" | conditions(deployments)] ++
        ["not ready:" | not_ready_logs(deployments)],
      "\n"
    )
  end

  # Why a Deployment did not end its rollout: its conditions, such as ProgressDeadlineExceeded.
  defp conditions(deployments) do
    for {dns, name} <- Map.keys(deployments) do
      conditions = json!(["-n", dns, "get", "deployment", name])["status"]["conditions"] || []

      "#{dns}/#{name}: " <>
        Enum.map_join(conditions, "; ", &"#{&1["type"]}=#{&1["status"]} #{&1["message"]}")
    end
  end

  # Why a new pod that runs is not ready: the last lines of its containers, now and before a
  # restart, with any credential taken out, since CI's log keeps what a test prints.
  defp not_ready_logs(deployments) do
    for {dns, _name} <- Map.keys(deployments) |> Enum.uniq_by(&elem(&1, 0)),
        pod <- json!(["-n", dns, "get", "pods", "--field-selector", "status.phase=Running"]),
        Map.has_key?(deployments, {dns, deployment(pod)}),
        Enum.any?(pod["status"]["containerStatuses"] || [], &(not &1["ready"])),
        previous <- [[], ["--previous"]] do
      name = pod["metadata"]["name"]

      logs = [
        "-n",
        dns,
        "logs",
        name,
        "--all-containers",
        "--ignore-errors",
        "--tail=40",
        "--request-timeout=10s"
      ]

      "#{dns}/#{name}#{if previous != [], do: " (before its restart)"}:\n" <>
        (kubectl(logs ++ previous) |> elem(0) |> redacted())
    end
  end

  defp surge(count, _replicas) when is_integer(count), do: count

  defp surge(percent, replicas) do
    {percent, "%"} = Integer.parse(percent)
    div(percent * replicas + 99, 100)
  end

  defp governance_node do
    [pod | _] =
      json!(["-n", "ehos-system", "get", "pods", "-l", "app.kubernetes.io/component=governance"])

    pod["spec"]["nodeName"]
  end

  # What the node has to allocate less what its pods request, in millicores.
  defp free(node) do
    allocatable = json!(["get", "node", node])["status"]["allocatable"]["cpu"] |> millicores()

    requested =
      for pod <- json!(["get", "pods", "-A", "--field-selector", "spec.nodeName=#{node}"]),
          pod["status"]["phase"] not in ["Succeeded", "Failed"],
          reduce: 0 do
        sum -> sum + pod_cpu(pod["spec"])
      end

    allocatable - requested
  end

  # A pod at a workload's priority that takes `millicores` of the node's CPU, and waits for it to run.
  defp filler!(ns, node, millicores, dir) do
    assert millicores > 0, "the node #{node} has less CPU free than the test leaves free"

    image =
      kubectl_stdout!([
        "-n",
        "ehos-system",
        "get",
        "deployment",
        "ehos-operator",
        "-o",
        "jsonpath={.spec.template.spec.containers[0].image}"
      ])

    manifest = %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{"name" => "filler", "namespace" => ns},
      "spec" => %{
        "nodeSelector" => %{"kubernetes.io/hostname" => node},
        "automountServiceAccountToken" => false,
        # `sleep` as the container's first process ignores SIGTERM: end it at once.
        "terminationGracePeriodSeconds" => 0,
        "securityContext" => %{
          "runAsNonRoot" => true,
          "runAsUser" => 65_534,
          "seccompProfile" => %{"type" => "RuntimeDefault"}
        },
        "containers" => [
          %{
            "name" => "filler",
            "image" => String.trim(image),
            "command" => ["sleep", "3600"],
            "resources" => %{
              "requests" => %{"cpu" => "#{millicores}m", "memory" => "16Mi"},
              "limits" => %{"memory" => "32Mi"}
            },
            "securityContext" => %{
              "allowPrivilegeEscalation" => false,
              "capabilities" => %{"drop" => ["ALL"]}
            }
          }
        ]
      }
    }

    kubectl!(["apply", "-f", write!(manifest, dir)])

    Enum.find_value(1..120, fn attempt ->
      if attempt > 1, do: Process.sleep(1_000)
      pod(ns, "filler")["status"]["phase"] == "Running"
    end) ||
      flunk(
        "the filling pod of #{millicores}m did not run within 120 s: " <>
          inspect(pod(ns, "filler")["status"])
      )

    %{name: "filler", uid: pod(ns, "filler")["metadata"]["uid"]}
  end

  defp pod(ns, name), do: json!(["-n", ns, "get", "pod", name])

  defp rolled_out!(dns, name),
    do: kubectl!(["-n", dns, "rollout", "status", "--timeout=5m", "deployment/#{name}"])

  defp await_or_flunk(what, seconds, fun, deployments) do
    Enum.find_value(1..seconds, fn attempt ->
      if attempt > 1, do: Process.sleep(1_000)
      fun.()
    end) || flunk("#{what} within #{seconds} s\n#{state(deployments)}")
  end

  # The scheduler's preemptions since `since`, from the events of every namespace.
  defp preemptions(since) do
    for event <- json!(["get", "events", "-A", "--field-selector", "reason=Preempted"]),
        at = event["lastTimestamp"] || event["eventTime"],
        at != nil,
        {:ok, at, _offset} = DateTime.from_iso8601(at),
        DateTime.compare(at, DateTime.truncate(since, :second)) != :lt,
        do:
          "#{event["metadata"]["namespace"]}/#{event["involvedObject"]["name"]}: #{event["message"]}"
  end

  # What the scheduler holds for a pod: its containers' CPU requests together, or its largest init
  # container's when that is larger.
  defp pod_cpu(spec) do
    request = fn container -> millicores(get_in(container, ["resources", "requests", "cpu"])) end
    containers = spec |> Map.get("containers", []) |> Enum.map(request) |> Enum.sum()
    init = spec |> Map.get("initContainers", []) |> Enum.map(request) |> Enum.max(fn -> 0 end)
    max(containers, init)
  end

  defp millicores(nil), do: 0

  defp millicores(quantity) do
    case Integer.parse(quantity) do
      {value, "m"} -> value
      {value, ""} -> value * 1000
      _other -> round(String.to_float(quantity) * 1000)
    end
  end

  # A kubectl `get` as JSON: the object, or a list's items.
  defp json!(args) do
    case kubectl_stdout!(args ++ ["-o", "json"]) |> Jason.decode!() do
      %{"kind" => "List", "items" => items} -> items
      %{"items" => items} -> items
      object -> object
    end
  end
end
