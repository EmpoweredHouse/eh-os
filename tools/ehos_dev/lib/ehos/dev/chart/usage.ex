defmodule Ehos.Dev.Chart.Usage do
  @moduledoc """
  Holds the memory and CPU the chart and the operator ask for to what the reference installation
  measurably uses, as D-241 sets them: `mix ehos.chart.check` runs it.

  It reads the pods from the rendered chart, `pods/2`, and the operator's from the functions that
  build them, and each pod's measured peak from `priv/reference_usage.json`, `derive/1`. `check/3`
  then refuses:

    * a pod with no entry in the file, unless this module says why it is sized otherwise;
    * a memory request below the pod's peak in the runs that derive the values, above it by more
      than 16Mi, or by more than one 16Mi step above the peak rounded up to 16Mi where the run that
      checks them used more, or below its peak in that run;
    * a pod this module says is not measured once the file holds it;
    * a container with no memory limit, a memory limit below twice its request or 128Mi above
      it, and any CPU limit;
    * a CPU request below the pod's mean, or below the 50m a pod of EHOS's release needs to start
      during an upgrade, 100m for the gateway;
    * requests that, with ehos_platform's, k3s's and the application's, do not fit what the minimum
      server has to allocate;
    * a Deployment of two or more replicas that adds a pod in a rollout, and a rolling Deployment of
      one replica that stops it (D-271), Kubernetes' default of 25% and 25% counted where it names
      none.

  It says the room a rollout of EHOS takes beside EHOS at rest: what the extra pods of the
  Deployments request. It does not hold that room to the minimum server, which does not have it
  beside the application (D-271).

  A pod's request is what the scheduler holds for it: the sum of its containers', or its largest
  init container's when that is larger.
  """

  @mib 1_048_576
  @step 16 * @mib

  # D-241: what the minimum server, `EhosPlatform.Install.minimum_server/0`, does not leave to
  # pods: the 1Gi reserve and the 100 MiB eviction threshold that EHOS sets for k3s, as
  # `system-reserved` and `eviction-hard` in `deploy/tofu/cloud-init/k3s.yaml.tftpl`. No CPU is
  # reserved.
  @reserve_mib 1024
  @eviction_mib 100

  # D-241: every role of EHOS's release starts together on an upgrade (#1984).
  @beam_millicores 50
  @gateway_millicores 100
  @gateway "ehos-system/ehos-gateway"

  # D-241: sized from their configuration, since their working set grows with their data, and
  # measured beside it: a request at least the peak, with no upper bound. A CloudNativePG Cluster
  # is always one of them.
  @configured %{
    "ehos-system/ehos-telemetry-store" =>
      "the log store, whose caches VictoriaLogs sizes from its memory limit"
  }

  # Pods of the chart that the measurement does not hold, each with why, until the next one does.
  @unmeasured %{
    "ehos-system/ehos-telemetry-platform-store" =>
      "EHOS's own log store came after the measurement (D-233); when it was measured, " <>
        "ehos-telemetry-store held its lines too, and it is sized as that store",
    "ehos-system/ehos-telemetry-security-store" =>
      "the security store came after the measurement (D-244), and holds lines no store held " <>
        "then: the ingress controller's access log and the cluster's own components; it is " <>
        "sized as ehos-telemetry-store, which held every line then",
    "ehos-system/ehos-telemetry-platform-collector" =>
      "EHOS's own log collector came after the measurement (D-246); when it was measured, " <>
        "ehos-telemetry-collector carried its lines too, and its request is an estimate of " <>
        "their part, so that EHOS's requests fit the minimum server"
  }

  @typedoc """
  How a pod's memory is sized (D-241): from the measurement, from its configuration with the
  measurement as a floor, from its source (a short Job the sampler missed), or not measured, each
  of the last two with why.
  """
  @type sized :: :measured | :configured | {:source, String.t()} | {:unmeasured, String.t()}

  @typedoc """
  A pod as the check reads it: its name, `namespace/name`, how many run, its containers and init
  containers, each a map with `"name"` and `"resources"`, whether it runs EHOS's release, and how
  its memory is sized.
  """
  @type pod :: %{
          required(:name) => String.t(),
          required(:replicas) => non_neg_integer(),
          required(:containers) => [map()],
          required(:init) => [map()],
          required(:beam) => boolean(),
          required(:sized) => sized(),
          optional(:rollout) => rollout(),
          optional(:matches) => Regex.t()
        }

  @typedoc """
  How a Deployment that rolls its pods replaces them: the pods it adds, and the pods it may stop,
  each resolved from its replicas as Kubernetes resolves a percentage.
  """
  @type rollout :: %{surge: non_neg_integer(), unavailable: non_neg_integer()}

  @typedoc "A pod's values in the file, derived from the runs that set them."
  @type measured :: %{
          peak_mib: non_neg_integer(),
          check_mib: non_neg_integer() | nil,
          mean_millicores: non_neg_integer() | nil,
          replicas: pos_integer(),
          one_sample: boolean()
        }

  @doc """
  The pods of a rendered chart: each Deployment, StatefulSet, DaemonSet, Job and CronJob, and each
  CloudNativePG `Cluster`, one pod for each instance. `image` is the digest the chart was rendered
  with: a container of that image that is not given a command of its own runs EHOS's release.

  The upgrade check (D-187), a hook that `helm template` does not render, runs with the governance
  plane's resources, and is read from them.
  """
  @spec pods([map()], String.t()) :: [pod()]
  def pods(documents, image) do
    pods = documents |> Enum.map(&pod(&1, image)) |> Enum.reject(&is_nil/1)
    pods ++ upgrade_check(pods)
  end

  defp pod(%{"kind" => "Cluster", "metadata" => metadata, "spec" => spec}, _image) do
    %{
      name: name(metadata),
      replicas: Map.get(spec, "instances", 1),
      containers: [%{"name" => "postgres", "resources" => Map.get(spec, "resources", %{})}],
      init: [],
      beam: false,
      sized: :configured
    }
  end

  defp pod(%{"kind" => kind, "metadata" => metadata, "spec" => spec}, image)
       when kind in ~w(Deployment StatefulSet DaemonSet Job CronJob) do
    spec = if kind == "CronJob", do: spec["jobTemplate"]["spec"], else: spec
    template = spec["template"]["spec"]
    containers = Map.get(template, "containers", [])
    name = name(metadata)

    replicas = Map.get(spec, "replicas", 1)

    %{
      name: name,
      # A DaemonSet runs one pod on the one node EHOS runs on.
      replicas: replicas,
      containers: containers,
      init: Map.get(template, "initContainers", []),
      beam: Enum.any?(containers, &beam?(&1, image)),
      sized: sized(name)
    }
    |> with_rollout(kind, spec, replicas)
  end

  defp pod(_document, _image), do: nil

  # A Deployment that rolls its pods, as Kubernetes does with its default of 25% and 25% when it
  # names none: a pod it adds rounds up, a pod it may stop rounds down, and when both come to none
  # it stops one.
  defp with_rollout(pod, "Deployment", spec, replicas) do
    case Map.get(spec, "strategy", %{}) do
      %{"type" => "Recreate"} ->
        pod

      strategy ->
        update = Map.get(strategy, "rollingUpdate", %{})
        surge = pods(Map.get(update, "maxSurge", "25%"), replicas, :up)
        unavailable = pods(Map.get(update, "maxUnavailable", "25%"), replicas, :down)
        unavailable = if surge == 0 and unavailable == 0, do: 1, else: unavailable

        Map.put(pod, :rollout, %{surge: surge, unavailable: unavailable})
    end
  end

  defp with_rollout(pod, _kind, _spec, _replicas), do: pod

  defp pods(count, _replicas, _round) when is_integer(count), do: count

  defp pods(percent, replicas, round) do
    {percent, "%"} = Integer.parse(percent)
    share = percent * replicas

    case round do
      :up -> div(share + 99, 100)
      :down -> div(share, 100)
    end
  end

  defp name(metadata), do: "#{metadata["namespace"]}/#{metadata["name"]}"

  defp beam?(container, image),
    do:
      String.ends_with?(container["image"] || "", "@" <> image) and
        not Map.has_key?(container, "command")

  defp sized(name) do
    case @unmeasured do
      %{^name => why} -> {:unmeasured, why}
      _measured -> if Map.has_key?(@configured, name), do: :configured, else: :measured
    end
  end

  defp upgrade_check(pods) do
    case Enum.find(pods, &String.ends_with?(&1.name, "/ehos-governance")) do
      %{name: governance, containers: [container | _sidecars]} ->
        [
          %{
            name: String.replace_suffix(governance, "-governance", "-upgrade-check"),
            replicas: 1,
            containers: [container],
            init: [],
            beam: true,
            sized: {:source, "it runs with governance.resources, as the migrations do"}
          }
        ]

      nil ->
        []
    end
  end

  @doc """
  Each pod's values in the file, by `namespace/name`: the highest of the runs `derived_from_runs`
  names, and the peak of the run `check_run` names. A pod's name drops the hash a Job or a
  DaemonSet adds. A pod is `one_sample` when no run gives it a mean CPU: a short Job, seen once.
  """
  @spec derive(map()) :: {:ok, %{String.t() => measured()}} | {:error, String.t()}
  def derive(%{"runs" => runs, "derived_from_runs" => [_ | _] = from} = file)
      when is_list(runs) do
    named = Enum.reject(from ++ [file["check_run"]], &is_nil/1)
    selected = Enum.filter(runs, &(&1["number"] in named))
    derived = Enum.filter(selected, &(&1["number"] in from))
    check = Enum.filter(selected, &(&1["number"] == file["check_run"]))

    cond do
      length(selected) != length(named) ->
        {:error, "the reference usage file holds no run #{inspect(named -- numbers(runs))}"}

      refused = Enum.find(selected, &(&1["refused"] not in [nil, []])) ->
        {:error,
         "run #{refused["number"]} of the reference usage file was refused by " <>
           "`mix ehos.reference_usage`: #{Enum.join(refused["refused"], "; ")}"}

      true ->
        {:ok, measured(by_pod(derived), by_pod(check))}
    end
  end

  def derive(_file),
    do: {:error, "the reference usage file names no runs to derive the values from"}

  defp numbers(runs), do: Enum.map(runs, & &1["number"])

  defp by_pod(runs) do
    for run <- runs, pod <- run["pods"], reduce: %{} do
      acc -> Map.update(acc, key(pod), [pod], &[pod | &1])
    end
  end

  defp key(pod),
    do: pod["namespace"] <> "/" <> Regex.replace(~r/-[0-9a-f]{8,10}$/, pod["workload"], "")

  defp measured(derived, check) do
    Map.new(derived, fn {name, seen} ->
      {name,
       %{
         peak_mib: highest(seen, "peak_working_set_mib"),
         check_mib: highest(Map.get(check, name, []), "peak_working_set_mib"),
         mean_millicores: highest(seen, "mean_cpu_millicores"),
         replicas: highest(seen, "replicas"),
         one_sample:
           Enum.all?(seen ++ Map.get(check, name, []), &is_nil(&1["mean_cpu_millicores"]))
       }}
    end)
  end

  defp highest(pods, field) do
    case for(pod <- pods, value = pod[field], value != nil, do: value) do
      [] -> nil
      values -> Enum.max(values)
    end
  end

  @doc """
  The requests of the pods EHOS installs beside the chart, which the node holds as well: the
  controllers of ehos_platform, as it installs them, and k3s's add-ons, as k3s's manifests write
  them. Each is a container's `resources`, by `namespace/name` as the file names its pod.
  """
  @spec others() :: %{String.t() => map()}
  def others do
    releases = Map.new(EhosPlatform.Install.prerequisite_releases(), &{&1.release, &1.values})

    %{
      "cnpg-system/cnpg-cloudnative-pg" => releases["cnpg"]["resources"],
      "cert-manager/cert-manager" => releases["cert-manager"]["resources"],
      "cert-manager/cert-manager-cainjector" =>
        releases["cert-manager"]["cainjector"]["resources"],
      "cert-manager/cert-manager-webhook" => releases["cert-manager"]["webhook"]["resources"],
      "cert-manager/trust-manager" => releases["trust-manager"]["resources"],
      "ehos-ingress/traefik" => releases["traefik"]["resources"],
      # k3s v1.37.1's own manifests; local-path-provisioner and svclb request nothing.
      "kube-system/coredns" => %{"requests" => %{"cpu" => "100m", "memory" => "70Mi"}},
      "kube-system/metrics-server" => %{"requests" => %{"cpu" => "100m", "memory" => "70Mi"}}
    }
  end

  @doc """
  Checks `pods` against `measured`, as `derive/1` gives it, with `others` as `others/0` gives them.
  Returns what the requests take of the minimum server, or each refusal, one sentence each.
  """
  @spec check(%{String.t() => measured()}, [pod()], %{String.t() => map()}) ::
          {:ok, String.t()} | {:error, [String.t()]}
  def check(measured, pods, others) do
    {memory, cpu} = sum(measured, pods, others)
    minimum = EhosPlatform.Install.minimum_server()
    budget = (minimum.memory_mib - @reserve_mib - @eviction_mib) * @mib

    {rollout_memory, rollout_cpu} = rollout_room(pods)

    refusals =
      Enum.flat_map(pods, &(refusals(&1, measured) ++ rollout_refusals(&1))) ++
        over(memory, budget, cpu, minimum)

    case refusals do
      [] ->
        {:ok,
         "every pod requests what it was measured to use; the requests take " <>
           "#{mib(memory)} of #{mib(budget)} MiB and #{cpu}m of #{minimum.millicores}m; " <>
           "a rollout of EHOS takes #{rollout_cpu}m and #{mib(rollout_memory)} MiB more while it runs"}

      _refused ->
        {:error, refusals}
    end
  end

  # D-271 (#3081): what the extra pods of a rollout request together. An upgrade rolls every
  # Deployment at once, and on a node without this room free the extra pods wait for it.
  defp rollout_room(pods) do
    for %{rollout: %{surge: surge}} = pod <- pods, reduce: {0, 0} do
      {memory, cpu} ->
        {memory + surge * request(pod, "memory"), cpu + surge * request(pod, "cpu")}
    end
  end

  # D-271: two or more replicas roll with no extra pod, as one keeps serving; one replica keeps its
  # extra pod, so the part it runs never stops.
  defp rollout_refusals(%{rollout: %{surge: surge}, replicas: replicas} = pod)
       when replicas >= 2 and surge > 0,
       do: [
         "#{pod.name} runs #{replicas} replicas and adds #{surge} pod in a rollout: give it " <>
           "maxSurge 0 and maxUnavailable 1, so that an upgrade takes no room for it (D-271)"
       ]

  defp rollout_refusals(%{rollout: %{unavailable: unavailable}, replicas: 1} = pod)
       when unavailable > 0,
       do: [
         "#{pod.name} runs 1 replica and stops it in a rollout: give it maxSurge 1 and " <>
           "maxUnavailable 0, so that it serves while its new pod starts (D-271)"
       ]

  defp rollout_refusals(_pod), do: []

  defp refusals(pod, measured) do
    limits(pod) ++
      limit_rule(pod) ++
      memory(pod, entry(measured, pod)) ++ cpu(pod, entry(measured, pod))
  end

  # A pod of the chart is measured under its own name. A pod the operator makes has a name of its
  # own in each environment, so its `matches` finds its entries; the largest peak stands for all.
  defp entry(measured, %{matches: matches}) do
    measured
    |> Enum.filter(fn {name, _values} -> Regex.match?(matches, name) end)
    |> Enum.map(fn {_name, values} -> values end)
    |> Enum.max_by(& &1.peak_mib, fn -> nil end)
  end

  defp entry(measured, pod), do: Map.get(measured, pod.name)

  defp measured_as?(name, %{matches: matches}), do: Regex.match?(matches, name)
  defp measured_as?(name, pod), do: name == pod.name

  defp limits(pod) do
    Enum.flat_map(pod.containers ++ pod.init, fn container ->
      limits = get_in(container, ["resources", "limits"]) || %{}

      [
        !Map.has_key?(limits, "memory") &&
          "#{pod.name}: its container #{container["name"]} has no memory limit (D-241)",
        Map.has_key?(limits, "cpu") &&
          "#{pod.name}: its container #{container["name"]} has a CPU limit, " <>
            "which EHOS sets none of (D-241)"
      ]
      |> Enum.filter(&is_binary/1)
    end)
  end

  # D-241: a container's memory limit is at least twice its request and 128Mi above it, however
  # the pod is sized. An init container runs one command to its end before the pod starts, such as
  # the collector's `chown`, so its limit is that command's and the rule does not hold it.
  defp limit_rule(pod) do
    for container <- pod.containers,
        request = request_of(container, "memory"),
        limits = get_in(container, ["resources", "limits"]) || %{},
        Map.has_key?(limits, "memory"),
        limit = quantity("memory", limits["memory"]),
        limit < max(2 * request, request + 128 * @mib),
        do:
          "#{pod.name}: its container #{container["name"]} has a memory limit of #{mib(limit)}Mi, " <>
            "below twice its request and 128Mi above it, #{mib(max(2 * request, request + 128 * @mib))}Mi (D-241)"
  end

  defp memory(%{sized: {:unmeasured, _why}} = pod, %{}),
    do: [
      "#{pod.name} is measured now: take it out of the pods Ehos.Dev.Chart.Usage says are not " <>
        "measured, so that its request is held to its peak"
    ]

  defp memory(%{sized: sized} = pod, nil) when sized in [:measured, :configured],
    do: [
      "#{pod.name} has no entry in tools/ehos_dev/priv/reference_usage.json. Measure it with " <>
        "`mix ehos.reference_usage`, or say in Ehos.Dev.Chart.Usage why it is sized otherwise"
    ]

  defp memory(%{sized: :measured} = pod, values) do
    request = request(pod, "memory")
    peak = values.peak_mib * @mib

    cond do
      request < peak ->
        [
          "#{pod.name} requests #{mib(request)}Mi of memory, below its peak of #{values.peak_mib} MiB (D-241)"
        ]

      request > highest_request(values) ->
        [
          "#{pod.name} requests #{mib(request)}Mi of memory, more than one 16Mi step above its peak of " <>
            "#{values.peak_mib} MiB: request at most #{mib(highest_request(values))}Mi (D-241)"
        ]

      request < (values.check_mib || 0) * @mib ->
        [
          "#{pod.name} requests #{mib(request)}Mi of memory, below the #{values.check_mib} MiB " <>
            "it used in the run that checks the values: raise it one 16Mi step, with why (D-241)"
        ]

      true ->
        []
    end
  end

  defp memory(%{sized: :configured} = pod, values) do
    request = request(pod, "memory")

    if request < values.peak_mib * @mib,
      do: [
        "#{pod.name} requests #{mib(request)}Mi of memory, below its peak of #{values.peak_mib} MiB (D-241)"
      ],
      else: []
  end

  defp memory(_pod, _values), do: []

  # D-241: at most 16Mi above the peak; a pod that the run that checks the values shows above its
  # peak rounded up to 16Mi gets one more 16Mi step.
  defp highest_request(%{peak_mib: peak, check_mib: check}) do
    rounded = ceil_step(peak * @mib)
    if (check || 0) * @mib > rounded, do: rounded + @step, else: peak * @mib + @step
  end

  defp cpu(pod, values) do
    request = request(pod, "cpu")
    floor = cpu_floor(pod)

    mean =
      if values && pod.sized in [:measured, :configured], do: values.mean_millicores, else: nil

    cond do
      request < floor ->
        [
          "#{pod.name} requests #{request}m of CPU, below the #{floor}m a pod of EHOS's release " <>
            "needs to start during an upgrade (D-241)"
        ]

      mean != nil and request < mean ->
        ["#{pod.name} requests #{request}m of CPU, below its mean of #{mean}m (D-241)"]

      true ->
        []
    end
  end

  defp cpu_floor(%{name: @gateway}), do: @gateway_millicores
  defp cpu_floor(%{beam: true}), do: @beam_millicores
  defp cpu_floor(_pod), do: 0

  # What the scheduler holds for one pod: its containers' requests together, or its largest init
  # container's, in bytes or millicores.
  defp request(pod, resource) do
    containers = pod.containers |> Enum.map(&request_of(&1, resource)) |> Enum.sum()
    init = pod.init |> Enum.map(&request_of(&1, resource)) |> Enum.max(fn -> 0 end)
    max(containers, init)
  end

  defp request_of(container, resource),
    do: quantity(resource, get_in(container, ["resources", "requests", resource]))

  # The requests of every pod on the minimum server: the chart's and the operator's, each short
  # Job once; then each pod of the file that none of them is, ehos_platform's, k3s's and the
  # application's, at its request or at what D-241's rule would request for it, the larger.
  defp sum(measured, pods, others) do
    own =
      Enum.reduce(pods, {0, 0}, fn pod, {memory, cpu} ->
        {memory + pod.replicas * request(pod, "memory"), cpu + pod.replicas * request(pod, "cpu")}
      end)

    beside =
      measured
      |> Enum.reject(fn {name, values} ->
        values.one_sample or Enum.any?(pods, &measured_as?(name, &1))
      end)

    # A pod beside the chart that the runs did not see, or saw only once, still holds its request.
    unseen =
      for {name, _resources} <- others,
          not Enum.any?(beside, fn {seen, _values} -> seen == name end),
          do: {name, %{peak_mib: 0, mean_millicores: 0, replicas: 1}}

    (beside ++ unseen)
    |> Enum.reduce(own, fn {name, values}, {memory, cpu} ->
      resources = %{"resources" => Map.get(others, name, %{})}
      rule_memory = ceil_step(values.peak_mib * @mib)

      {memory + values.replicas * max(request_of(resources, "memory"), rule_memory),
       cpu + values.replicas * max(request_of(resources, "cpu"), values.mean_millicores || 0)}
    end)
  end

  defp over(memory, budget, cpu, minimum) do
    [
      memory > budget &&
        "the requests take #{mib(memory)} MiB of memory, more than the #{mib(budget)} MiB that " <>
          "the minimum server's #{minimum.memory_mib} MiB leaves after k3s's reserve and the kubelet's " <>
          "eviction threshold (D-241)",
      cpu > minimum.millicores &&
        "the requests take #{cpu}m of CPU, more than the minimum server's " <>
          "#{minimum.millicores}m (D-241)"
    ]
    |> Enum.filter(&is_binary/1)
  end

  defp ceil_step(bytes), do: div(bytes + @step - 1, @step) * @step

  defp mib(bytes), do: div(bytes + @mib - 1, @mib)

  @memory_units %{
    "" => 1,
    "k" => 1000,
    "M" => 1_000_000,
    "G" => 1_000_000_000,
    "Ki" => 1024,
    "Mi" => @mib,
    "Gi" => 1024 * @mib,
    "Ti" => 1024 * 1024 * @mib
  }

  # A Kubernetes quantity: memory in bytes, CPU in millicores; none is 0.
  defp quantity(_resource, nil), do: 0

  defp quantity("cpu", value) do
    case Regex.run(~r/^(\d+)m$/, to_string(value), capture: :all_but_first) do
      [millicores] -> String.to_integer(millicores)
      nil -> round(number(value) * 1000)
    end
  end

  defp quantity("memory", value) do
    [number, unit] =
      Regex.run(~r/^([\d.]+)([A-Za-z]*)$/, to_string(value), capture: :all_but_first)

    ceil(number(number) * Map.fetch!(@memory_units, unit))
  end

  defp number(value) when is_number(value), do: value

  defp number(value) do
    {number, ""} = Float.parse(value)
    number
  end
end
