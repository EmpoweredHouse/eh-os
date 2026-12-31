defmodule Ehos.Cluster.RolloutRoomTest do
  # D-271 (#3081): a rollout of EHOS's Deployments takes only the room of the extra pods its
  # Deployments of one replica add, so on a node with that room free, and a little more, it stops
  # no workload. On 31 December 2026, every Deployment added a pod at once, the extra pods asked for
  # 353m of CPU with 228m free, and EHOS's pods preempted an application's.
  #
  # The test fills the node with a pod at a workload's priority, 0, to the room the rollout takes
  # now and half the room the Deployments of two or more replicas took before. It then restarts
  # every rolling Deployment of the chart at once, as an upgrade replaces their pods, and holds that
  # the scheduler preempted no pod and the filling pod kept running.
  #
  # What it does not cover: an upgrade between two releases (the migrations, the hooks, the
  # operator's pods in the environments that start again after it), a node of 2 CPUs, and an
  # application's answers over HTTP. It holds the cause of #3081's outage, the preemption.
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
    on_exit(fn -> kubectl(["delete", "namespace", ns, "--wait=false"]) end)

    deployments = rolling_deployments()
    for {dns, name} <- Map.keys(deployments), do: rolled_out!(dns, name)

    %{ns: ns, deployments: deployments}
  end

  test "a rollout of every Deployment of EHOS's at once preempts no workload on a nearly full node",
       %{ns: ns, deployments: deployments, tmp_dir: dir} do
    room = room(deployments, :now)
    before = room(deployments, :default)

    assert before > room,
           "the chart has no Deployment of two or more replicas, so the test shows nothing: " <>
             "#{inspect(Map.keys(deployments))}"

    # The room left free: the rollout's, and half of what the Deployments of two or more replicas
    # added before D-271, so that the rollout of before would not fit.
    free_after_filler = room + div(before - room, 2)
    node = governance_node()
    filler = filler!(ns, node, free(node) - free_after_filler, dir)
    since = DateTime.utc_now()

    for {dns, name} <- Map.keys(deployments),
        do: kubectl!(["-n", dns, "rollout", "restart", "deployment/#{name}"])

    for {dns, name} <- Map.keys(deployments), do: rolled_out!(dns, name)

    assert preemptions(since) == [],
           "the rollout took #{room}m of #{free_after_filler}m free, and preempted:\n" <>
             Enum.join(preemptions(since), "\n")

    pod = pod(ns, filler.name)

    assert {pod["metadata"]["uid"], pod["status"]["phase"], pod["metadata"]["deletionTimestamp"]} ==
             {filler.uid, "Running", nil}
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

  # The CPU the extra pods of a rollout request: as the chart rolls now, or with Kubernetes'
  # default, one extra pod each, as before D-271.
  defp room(deployments, how) do
    deployments
    |> Map.values()
    |> Enum.map(fn deployment ->
      pods = if how == :now, do: deployment.surge, else: 1
      pods * deployment.cpu
    end)
    |> Enum.sum()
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

    await("the filling pod of #{millicores}m did not run", 120, fn ->
      pod(ns, "filler")["status"]["phase"] == "Running"
    end)

    %{name: "filler", uid: pod(ns, "filler")["metadata"]["uid"]}
  end

  defp pod(ns, name), do: json!(["-n", ns, "get", "pod", name])

  defp rolled_out!(dns, name),
    do: kubectl!(["-n", dns, "rollout", "status", "--timeout=5m", "deployment/#{name}"])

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
