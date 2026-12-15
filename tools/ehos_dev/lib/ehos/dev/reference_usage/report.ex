defmodule Ehos.Dev.ReferenceUsage.Report do
  @moduledoc """
  Turns the samples `Ehos.Dev.ReferenceUsage` took into what one run of it found, adds that run to
  `priv/reference_usage.json`, and prints it as a table.

  Per workload: the most working set and anonymous memory any one of its pods held, its start
  included; its mean CPU per pod over the samples; the mean CPU of its pods' first minute, for a
  pod started while the samples ran; the CPUs its pods were allowed; and the seconds each of its
  pods took to become ready in EHOS's upgrade. For the node and for k3s: the most working set and
  anonymous memory, the mean CPU, and the highest mean CPU of any minute. Then the node's memory
  per phase of the scenario, and how much more the node held with one more ephemeral environment.
  The node's figures include the sampler's own `docker exec`, whose mean CPU is given beside them.

  Memory is given in MiB, rounded up; CPU in millicores, rounded.
  """

  alias Ehos.Dev.ReferenceUsage.Cgroup
  alias Ehos.Dev.ReferenceUsage.Pods

  @schema "ehos.reference_usage/v1"
  # A pod's start, and the window of the node's highest mean CPU.
  @minute_ms 60_000
  @mib 1_048_576

  @typedoc """
  One sample: when it was taken, in which phase of the scenario, what the cgroups held, and the
  pods by UID as they were listed then.
  """
  @type sample :: %{
          at: DateTime.t(),
          phase: String.t(),
          readings: Cgroup.readings(),
          pods: %{String.t() => Pods.pod()}
        }

  @doc "The schema the file names, which changes when its shape does."
  @spec schema() :: String.t()
  def schema, do: @schema

  @doc """
  What the samples, oldest first, say: `"pods"`, `"node"`, `"k3s"`, `"sampler"` and `"phases"`, as
  the file holds them. `upgrade` names the phase in which EHOS was upgraded: a pod made in it says how many
  seconds it took to become ready.
  """
  @spec summarize([sample()], String.t()) :: map()
  def summarize([_first, _second | _rest] = samples, upgrade) do
    %{
      "pods" => pods(samples, upgrade),
      "node" => cgroup(samples, & &1.readings.node),
      "k3s" => cgroup(samples, & &1.readings.k3s),
      "sampler" => sampler(samples),
      "phases" => phases(samples)
    }
  end

  # The mean CPU the samples' own reading used in the node, from the first sample to the last: each
  # sample after the first says what it cost. A missed sample's reading is not counted, so a run
  # with missed samples gives less than it cost. `nil` when no sample says it.
  defp sampler([first | later]) do
    costs = for %{readings: %{sampler_cpu_usec: usec}} <- later, is_integer(usec), do: usec
    ms = DateTime.diff(List.last(later).at, first.at, :millisecond)

    if costs != [] and ms > 0,
      do: %{"mean_cpu_millicores" => round(Enum.sum(costs) / ms)}
  end

  @doc """
  How much more the node held with one more ephemeral environment: its mean working set over the
  last minute of the phase `with`, once the environment was ready, less that over the last minute
  of the phase `without`, before it was made, in MiB; and the most working set the pods of the
  environment's namespace held together. `nil` for a figure the samples cannot give.
  """
  @spec ephemeral([sample()], String.t(), String.t(), String.t()) :: map()
  def ephemeral(samples, without, with, namespace) do
    before = last_minute_mean(samples, without)
    after_ = last_minute_mean(samples, with)

    pods_peak =
      samples
      |> Enum.map(fn sample ->
        for {uid, %{namespace: ^namespace}} <- sample.pods,
            reading = sample.readings.pods[uid],
            reading != nil,
            reduce: 0,
            do: (sum -> sum + reading.working_set)
      end)
      |> Enum.max(fn -> 0 end)

    %{
      "namespace" => namespace,
      "node_increase_mib" => if(before && after_, do: mib(max(after_ - before, 0))),
      "pods_peak_working_set_mib" => mib(pods_peak)
    }
  end

  defp last_minute_mean(samples, phase) do
    case Enum.filter(samples, &(&1.phase == phase)) do
      [] ->
        nil

      in_phase ->
        last = List.last(in_phase).at

        in_phase
        |> Enum.filter(&(DateTime.diff(last, &1.at, :millisecond) <= @minute_ms))
        |> Enum.map(& &1.readings.node.working_set)
        |> then(&div(Enum.sum(&1), length(&1)))
    end
  end

  # Per workload, its pods' samples: each pod's peak is a pod's, and the table names the workload.
  defp pods(samples, upgrade) do
    samples
    |> Enum.flat_map(fn sample ->
      for {uid, reading} <- sample.readings.pods,
          pod = sample.pods[uid],
          pod != nil,
          do: {{pod.namespace, pod.workload}, uid, sample, reading}
    end)
    |> Enum.group_by(&elem(&1, 0), &Tuple.delete_at(&1, 0))
    |> Enum.map(fn {{namespace, workload}, seen} ->
      workload(namespace, workload, seen, samples, upgrade)
    end)
    |> Enum.sort_by(&{&1["namespace"], &1["workload"]})
  end

  defp workload(namespace, workload, seen, samples, upgrade) do
    by_pod = Enum.group_by(seen, &elem(&1, 0), &Tuple.delete_at(&1, 0))
    readings = Enum.map(seen, &elem(&1, 2))
    last = List.last(samples)

    %{
      "namespace" => namespace,
      "workload" => workload,
      "replicas" => max(Enum.count(seen, fn {_uid, sample, _r} -> sample.at == last.at end), 1),
      "pods_seen" => map_size(by_pod),
      "peak_working_set_mib" => readings |> Enum.map(& &1.working_set) |> Enum.max() |> mib(),
      "peak_anon_mib" => readings |> Enum.map(& &1.anon) |> Enum.max() |> mib(),
      "mean_cpu_millicores" => mean_cpu(Map.values(by_pod)),
      "start_cpu_millicores" => start_cpu(by_pod, hd(samples)),
      "allowed_cpus" => readings |> Enum.map(& &1.cpus) |> Enum.uniq() |> Enum.sort(),
      "ready_seconds" => ready_seconds(by_pod, upgrade)
    }
  end

  # Each pod's CPU between two of its samples, over the time between them, all pods together: one
  # pod's mean.
  defp mean_cpu(pods_samples) do
    {usec, ms} =
      for pod_samples <- pods_samples,
          [{s1, r1}, {s2, r2}] <- Enum.chunk_every(pod_samples, 2, 1, :discard),
          reduce: {0, 0} do
        {usec, ms} ->
          {usec + max(r2.cpu_usec - r1.cpu_usec, 0),
           ms + DateTime.diff(s2.at, s1.at, :millisecond)}
      end

    if ms > 0, do: round(usec / ms)
  end

  # A pod made after the first sample: the CPU it used from its making until its last sample within
  # its first minute, over that time. The most of any such pod, or `nil` when none was.
  defp start_cpu(by_pod, first) do
    by_pod
    |> Enum.reject(fn {uid, _pod_samples} -> Map.has_key?(first.readings.pods, uid) end)
    |> Enum.flat_map(fn {uid, pod_samples} -> first_minute(uid, pod_samples) end)
    |> Enum.max(fn -> nil end)
  end

  defp first_minute(uid, [{sample, _reading} | _] = pod_samples) do
    with %{created: %DateTime{} = created} <- sample.pods[uid],
         [_ | _] = within <- Enum.filter(pod_samples, &within_minute?(&1, created)) do
      {s, r} = List.last(within)
      [round(r.cpu_usec / DateTime.diff(s.at, created, :millisecond))]
    else
      _other -> []
    end
  end

  defp within_minute?({sample, _reading}, created),
    do: DateTime.diff(sample.at, created, :millisecond) in 1..@minute_ms

  # The pods made in the upgrade's phase, and the seconds from each one's making to its readiness,
  # as it was last listed.
  defp ready_seconds(by_pod, upgrade) do
    for {uid, pod_samples} <- by_pod,
        {first_sample, _reading} = hd(pod_samples),
        first_sample.phase == upgrade,
        {last_sample, _reading} = List.last(pod_samples),
        %{created: %DateTime{} = created, ready: %DateTime{} = ready} <- [last_sample.pods[uid]],
        do: DateTime.diff(ready, created, :second)
  end

  defp cgroup(samples, reading_of) do
    timed = for sample <- samples, reading = reading_of.(sample), do: {sample.at, reading}

    case timed do
      [] ->
        nil

      _seen ->
        %{
          "peak_working_set_mib" =>
            timed |> Enum.map(&elem(&1, 1).working_set) |> Enum.max() |> mib(),
          "peak_anon_mib" => timed |> Enum.map(&elem(&1, 1).anon) |> Enum.max() |> mib(),
          "mean_cpu_millicores" => rate(hd(timed), List.last(timed)),
          "peak_minute_cpu_millicores" => peak_minute(timed)
        }
    end
  end

  defp rate({at1, r1}, {at2, r2}) do
    ms = DateTime.diff(at2, at1, :millisecond)
    if ms > 0, do: round(max(r2.cpu_usec - r1.cpu_usec, 0) / ms)
  end

  # The highest mean CPU over any minute: from each sample to the first one a minute or more later.
  defp peak_minute(timed) do
    timed
    |> Enum.with_index()
    |> Enum.flat_map(fn {start, index} -> minute_from(start, Enum.drop(timed, index + 1)) end)
    |> Enum.max(fn -> rate(hd(timed), List.last(timed)) end)
  end

  defp minute_from({at, _reading} = start, later) do
    case Enum.find(later, fn {then, _} -> DateTime.diff(then, at, :millisecond) >= @minute_ms end) do
      nil -> []
      finish -> [rate(start, finish)]
    end
  end

  defp phases(samples) do
    samples
    |> Enum.chunk_by(& &1.phase)
    |> Enum.map(fn [first | _] = in_phase ->
      last = List.last(in_phase)
      node = Enum.map(in_phase, & &1.readings.node)

      %{
        "name" => first.phase,
        "started_at" => DateTime.to_iso8601(first.at),
        "ended_at" => DateTime.to_iso8601(last.at),
        "node_peak_working_set_mib" => node |> Enum.map(& &1.working_set) |> Enum.max() |> mib(),
        "node_mean_cpu_millicores" =>
          rate({first.at, first.readings.node}, {last.at, last.readings.node})
      }
    end)
  end

  @doc "Bytes in MiB, rounded up."
  @spec mib(non_neg_integer()) :: non_neg_integer()
  def mib(bytes), do: div(bytes + @mib - 1, @mib)

  @doc """
  The file with `run` added as its next run: `existing` is the file as it was, decoded, or `nil`
  for a new one. A file of another schema is refused rather than mixed.
  """
  @spec add_run(map() | nil, map()) :: {:ok, map()} | {:error, String.t()}
  def add_run(nil, run), do: add_run(%{"schema" => @schema, "runs" => []}, run)

  def add_run(%{"schema" => @schema, "runs" => runs} = file, run) when is_list(runs),
    do: {:ok, %{file | "runs" => runs ++ [Map.put(run, "number", length(runs) + 1)]}}

  def add_run(_file, _run),
    do: {:error, "the file is not of the schema #{@schema}; move it away, or pass --new"}

  @doc """
  The mean seconds between two samples, one decimal, as the samples' own times give it: a sample
  takes its own time beside the interval it waits.
  """
  @spec mean_interval_seconds([sample()]) :: float() | nil
  def mean_interval_seconds([first, _second | _rest] = samples) do
    last = List.last(samples)
    Float.round(DateTime.diff(last.at, first.at, :millisecond) / 1000 / (length(samples) - 1), 1)
  end

  def mean_interval_seconds(_samples), do: nil

  # The share of a source's requests that may fail, in the phase that is read, before its run
  # measured something else than the traffic it names: the warm-up and the steady traffic, never
  # the rollout and the upgrade, where EHOS ends data sessions (D-116) and restarts governance under
  # every page. The console's people are read only in the warm-up, which one person walks alone;
  # a renewal may never fail, in any phase.
  @failure_limits %{
    "ledger" => {"steady", 0.05},
    "sql" => {"steady", 0.05},
    "mcp" => {"steady", 0.05},
    "warm_console" => {"warm", 0},
    "warm_mcp" => {"warm", 0},
    "ledger_credential" => {:all, 0},
    "mcp_token" => {:all, 0}
  }

  @doc """
  The sources of `run` whose requests failed more than they may, each as a line that says how
  many failed and in which phase: the warm-up and a renewal may not fail at all; ledger, the
  data session and the assistant may fail 5% of their requests in the steady traffic, and any
  number in the rollout and the upgrade, which break them by design. The console's people are
  read only in the warm-up.

      iex> Ehos.Dev.ReferenceUsage.Report.refused_sources(%{"requests" => %{
      ...>   "ledger" => %{"phases" => %{"steady" => %{"sent" => 1000, "failed" => 60}}},
      ...>   "sql" => %{"phases" => %{"steady" => %{"sent" => 300, "failed" => 9},
      ...>                            "rollout" => %{"sent" => 60, "failed" => 40}}},
      ...>   "warm_console" => %{"phases" => %{"warm" => %{"sent" => 43, "failed" => 1}}},
      ...>   "console" => %{"phases" => %{"steady" => %{"sent" => 90, "failed" => 80}}},
      ...>   "mcp_token" => %{"phases" => %{"steady" => %{"sent" => 1, "failed" => 0},
      ...>                                  "upgrade" => %{"sent" => 1, "failed" => 1}}}
      ...> }})
      ["ledger: 60 of 1000 requests failed in steady", "mcp_token: 1 of 2 requests failed", "warm_console: 1 of 43 requests failed in warm"]
  """
  @spec refused_sources(map()) :: [String.t()]
  def refused_sources(run) do
    for {name, counts} <- Enum.sort(run["requests"] || %{}),
        {phase, limit} <- [@failure_limits[name]],
        %{"sent" => sent, "failed" => failed} <- [read(counts["phases"], phase)],
        failed > limit * sent,
        do: "#{name}: #{failed} of #{sent} requests failed" <> in_phase(phase)
  end

  defp read(phases, :all) do
    Enum.reduce(Map.values(phases || %{}), %{"sent" => 0, "failed" => 0}, fn counts, total ->
      %{"sent" => total["sent"] + counts["sent"], "failed" => total["failed"] + counts["failed"]}
    end)
  end

  defp read(phases, phase), do: Map.get(phases || %{}, phase, %{"sent" => 0, "failed" => 0})

  defp in_phase(:all), do: ""
  defp in_phase(phase), do: " in " <> phase

  @doc "A run as a table a person reads: each workload, then the node, k3s and the environment."
  @spec table(map()) :: String.t()
  def table(run) do
    header = ["pod", "replicas", "peak MiB", "anon MiB", "mean m", "start m", "CPUs", "ready s"]

    rows =
      for pod <- run["pods"] do
        [
          "#{pod["namespace"]}/#{pod["workload"]}",
          pod["replicas"],
          pod["peak_working_set_mib"],
          pod["peak_anon_mib"],
          pod["mean_cpu_millicores"],
          pod["start_cpu_millicores"],
          Enum.join(pod["allowed_cpus"], ","),
          pod["ready_seconds"] |> Enum.max(fn -> nil end)
        ]
      end ++
        for name <- ["node", "k3s"], cgroup = run[name], cgroup != nil do
          [
            name,
            "",
            cgroup["peak_working_set_mib"],
            cgroup["peak_anon_mib"],
            cgroup["mean_cpu_millicores"],
            "peak minute #{cgroup["peak_minute_cpu_millicores"]}",
            "",
            ""
          ]
        end

    columns(header, rows) <>
      sampler_line(run["sampler"]) <>
      ephemeral_line(run["ephemeral"]) <> requests_line(run["requests"])
  end

  defp sampler_line(%{"mean_cpu_millicores" => cpu}),
    do:
      "\nThe node's CPU includes the sampler's own reading of the cgroups: " <>
        "#{cpu} millicores on average."

  defp sampler_line(_none), do: ""

  defp requests_line(requests) when is_map(requests) and map_size(requests) > 0 do
    "\nRequests, failed of sent, by phase:" <>
      Enum.map_join(Enum.sort(requests), "", fn {name, counts} ->
        phases =
          Enum.map_join(Enum.sort(counts["phases"] || %{}), ", ", fn {phase, n} ->
            "#{phase} #{n["failed"]}/#{n["sent"]}"
          end)

        pages =
          case counts["failed_pages"] do
            [_ | _] = paths -> "; failed pages: " <> Enum.join(paths, " ")
            _none -> ""
          end

        "\n  #{name}: #{phases}#{pages}"
      end)
  end

  defp requests_line(_none), do: ""

  defp ephemeral_line(%{"node_increase_mib" => increase, "pods_peak_working_set_mib" => pods}),
    do:
      "\nOne more ephemeral environment: the node held #{increase} MiB more; its pods #{pods} MiB."

  defp ephemeral_line(_none), do: ""

  defp columns(header, rows) do
    cells = Enum.map([header | rows], fn row -> Enum.map(row, &cell/1) end)

    widths =
      cells
      |> Enum.zip_with(& &1)
      |> Enum.map(fn column -> column |> Enum.map(&String.length/1) |> Enum.max() end)

    Enum.map_join(cells, "\n", fn row ->
      row
      |> Enum.zip(widths)
      |> Enum.with_index()
      |> Enum.map_join("  ", fn
        {{text, width}, 0} -> String.pad_trailing(text, width)
        {{text, width}, _index} -> String.pad_leading(text, width)
      end)
      |> String.trim_trailing()
    end)
  end

  defp cell(nil), do: "-"
  defp cell(value), do: to_string(value)
end
