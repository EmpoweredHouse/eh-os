defmodule Ehos.Operator.CollectorLosses do
  @moduledoc """
  Says in the operator's log, which is one of EHOS's own, how many log lines each log collector
  dropped (D-234). A collector keeps the lines it has not sent in a queue on its node's disk; a full
  queue drops new lines, and a destination can refuse a line for good. The collector counts both,
  per exporter, in its own metrics, which this reads every minute from each collector's pod. When
  a count has grown since the last reading, or is above zero for a collector not read before, this
  writes a warning with the node, the exporter, the lines dropped since the last reading and the
  lines dropped since that collector started. A count that went down is a collector that started
  again in the same pod, and counts from zero.

  While a collector's count is above zero, this says its totals again every hour, so a total
  written while EHOS's own lines could not leave reaches the store and the receiver once they can.

  Only the replica that leads reads, as only it runs the controllers: the process named `:leader`
  runs on it alone. A collector that does not answer is read again at the next reading; its count
  is kept, so nothing is said twice.
  """

  use GenServer

  require Logger

  alias Ehos.Operator.CollectorMetrics
  alias Ehos.Operator.Kube

  # The collector's own counters of the log records its exporters dropped: refused by a full
  # queue, and refused for good by the destination after the retries.
  @dropped ~r/^otelcol_exporter_(?:enqueue|send)_failed_log_records(?:_total)?\{([^}]*)\}\s+(\S+)/m
  # An exporter's name as the collector's configuration writes it, `type/name`: anything else,
  # a newline among it, does not reach the operator's log.
  @exporter ~r/(?:^|,)exporter="([\w.\/-]{1,64})"/

  # How often totals above zero are said again.
  @repeat :timer.hours(1)

  # How many collectors are read side by side.
  @readers 16

  @typedoc "Each exporter's count of dropped log records, by the exporter's name."
  @type counts :: %{String.t() => non_neg_integer()}

  @typedoc """
  What a collector's last reading found: its counts, and when, in monotonic milliseconds, its
  totals were last said.
  """
  @type seen :: %{counts: counts(), said: integer()}

  @typedoc """
  What a reading needs and what it found: the connection to the Kubernetes API, the collectors'
  namespace and pod labels, and what each collector pod's last reading found, by its uid.
  """
  @type state :: %{
          conn: K8s.Conn.t(),
          namespace: String.t(),
          labels: %{String.t() => String.t()},
          interval: pos_integer(),
          reading_timeout: pos_integer(),
          leader: atom(),
          seen: %{String.t() => seen()}
        }

  @doc """
  Starts it. Options:

    * `:conn` — the connection to the Kubernetes API, required;
    * `:collector` — where the collectors run, the chart's `telemetry` peer of the environments'
      settings (`Ehos.Operator.Environment`), with its `"namespace"` and `"podLabels"`, required;
    * `:interval` — milliseconds between readings; defaults to a minute;
    * `:reading_timeout` — milliseconds one collector's reading may take before it is dropped and
      its count kept; defaults to 15 seconds, longer than the reader's own bound on an answer,
      `Ehos.Operator.CollectorMetricsImpl`'s 10 seconds;
    * `:leader` — the name of the process that runs only on the replica that leads; defaults to
      `Ehos.Operator.Manager`, bonny's supervisor of the controllers;
    * `:name` — defaults to the module.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc """
  The count of dropped log records of each exporter in `text`, a collector's metrics in
  Prometheus' text format: the sum of its two counters, whatever other labels they carry.
  """
  @spec counts(String.t()) :: counts()
  def counts(text) do
    for [_line, labels, value] <- Regex.scan(@dropped, text),
        [_match, exporter] <- [Regex.run(@exporter, labels) || [nil, nil]],
        exporter != nil,
        count = number(value),
        count != nil,
        reduce: %{} do
      acc -> Map.update(acc, exporter, count, &(&1 + count))
    end
  end

  @doc """
  Reads every collector once, at `now` in monotonic milliseconds, and writes a warning for each
  count that grew, as the moduledoc says. Answers the state to compare the next reading with.
  """
  @spec read(state(), integer()) :: state()
  def read(state, now) do
    case Kube.current().list(state.conn, "v1", "Pod", state.namespace, state.labels) do
      {:ok, pods} ->
        # Side by side, so a few collectors that do not answer do not hold up the others; a
        # reading that does not end in time is dropped, and its collector's count kept.
        seen =
          pods
          |> Task.async_stream(&read_pod(&1, state.seen, now),
            max_concurrency: @readers,
            timeout: state.reading_timeout,
            on_timeout: :kill_task
          )
          |> Enum.zip_with(pods, &read_or_kept(&1, &2, state.seen))
          |> Map.new()
          |> Map.reject(fn {_uid, seen} -> is_nil(seen) end)

        %{state | seen: seen}

      {:error, reason} ->
        Logger.warning("Reading the log collectors' pods: #{inspect(reason)}")
        state
    end
  end

  @impl true
  def init(opts) do
    collector = Keyword.fetch!(opts, :collector)

    state = %{
      conn: Keyword.fetch!(opts, :conn),
      namespace: Map.fetch!(collector, "namespace"),
      labels: Map.fetch!(collector, "podLabels"),
      interval: Keyword.get(opts, :interval, :timer.minutes(1)),
      reading_timeout: Keyword.get(opts, :reading_timeout, :timer.seconds(15)),
      leader: Keyword.get(opts, :leader, Ehos.Operator.Manager),
      seen: %{}
    }

    Process.send_after(self(), :read, state.interval)
    {:ok, state}
  end

  @impl true
  def handle_info(:read, state) do
    Process.send_after(self(), :read, state.interval)

    if GenServer.whereis(state.leader),
      do: {:noreply, read(state, System.monotonic_time(:millisecond))},
      else: {:noreply, %{state | seen: %{}}}
  end

  defp read_or_kept({:ok, entry}, _pod, _seen), do: entry

  defp read_or_kept({:exit, _reason}, pod, seen) do
    uid = get_in(pod, ["metadata", "uid"])
    {uid, Map.get(seen, uid)}
  end

  # A pod's uid and what its reading found, or its uid and nil when it has no address yet, or did
  # not answer and was never read: then a later reading takes it as new.
  defp read_pod(pod, seen, now) do
    uid = get_in(pod, ["metadata", "uid"])
    before = Map.get(seen, uid)

    case pod_address(pod) do
      nil -> {uid, before}
      address -> {uid, read_address(pod, address, before, now)}
    end
  end

  defp read_address(pod, address, before, now) do
    case CollectorMetrics.current().read(address) do
      {:ok, text} ->
        report(pod, before, counts(text), now)

      {:error, message} ->
        Logger.warning(
          "Reading the log collector #{who(pod)}: #{message}; trying again at the next reading"
        )

        before
    end
  end

  # Says each count that grew, or every total above zero once @repeat has passed since they were
  # last said, and answers what the next reading compares with. A count that went down is a
  # collector that started again in the same pod: the last totals of its run before are said once,
  # and its counts are compared with none.
  defp report(pod, before, counts, now) do
    before = restarted(pod, before, counts)

    cond do
      say_growth(pod, before, counts) ->
        %{counts: counts, said: now}

      repeat?(before, counts, now) ->
        say_totals(pod, counts)
        %{counts: counts, said: now}

      true ->
        %{counts: counts, said: if(before, do: before.said, else: now)}
    end
  end

  # Says each count that grew since `before`, and answers whether one did.
  defp say_growth(pod, before, counts) do
    earlier = if before, do: before.counts, else: %{}

    grown =
      for {exporter, total} <- Enum.sort(counts),
          dropped = total - Map.get(earlier, exporter, 0),
          dropped > 0 do
        Logger.warning(
          "The log collector #{who(pod)} dropped #{dropped} log lines for #{exporter}, " <>
            "#{total} since it started: its queue on the node was full, or the destination " <>
            "refused them (D-234)."
        )
      end

    grown != []
  end

  defp repeat?(nil, _counts, _now), do: false

  defp repeat?(before, counts, now),
    do: now - before.said >= @repeat and Enum.any?(counts, &above_zero?/1)

  defp say_totals(pod, counts) do
    for {exporter, total} <- Enum.sort(counts), total > 0 do
      Logger.warning(
        "The log collector #{who(pod)} has dropped #{total} log lines for #{exporter} " <>
          "since it started (D-234)."
      )
    end

    :ok
  end

  defp restarted(_pod, nil, _counts), do: nil

  defp restarted(pod, before, counts) do
    if Enum.any?(before.counts, fn {exporter, total} -> total > Map.get(counts, exporter, 0) end) do
      for {exporter, total} <- Enum.sort(before.counts), total > 0 do
        Logger.warning(
          "The log collector #{who(pod)} started again: before, it had dropped #{total} log " <>
            "lines for #{exporter} by its last reading (D-234)."
        )
      end

      nil
    else
      before
    end
  end

  defp above_zero?({_exporter, total}), do: total > 0

  defp who(pod) do
    "#{get_in(pod, ["metadata", "name"])} on node #{node_name(pod)}"
  end

  defp pod_address(%{"status" => %{"phase" => "Running", "podIP" => ip}}) when is_binary(ip),
    do: ip

  defp pod_address(_pod), do: nil

  defp node_name(pod), do: get_in(pod, ["spec", "nodeName"]) || "unknown"

  # A counter's value, which Prometheus' format may write as a float.
  defp number(value) do
    case Float.parse(value) do
      {float, ""} when float >= 0 -> trunc(float)
      _ -> nil
    end
  end
end
