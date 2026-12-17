defmodule Ehos.Operator.CollectorLossesTest do
  # D-238: the operator says in its own log how many lines each log collector dropped, from the
  # collector's own counters. That a real collector serves these counters under these names is
  # CI's Cluster job's (test/cluster/telemetry_failover_test.exs).
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.Operator.CollectorLosses
  alias Ehos.Operator.CollectorMetricsMock
  alias Ehos.Operator.KubeMock

  @conn %K8s.Conn{}
  @namespace "ehos-system"
  # D-246: the labels both collectors' pods carry, not those of the one workloads send to.
  @labels %{"ehos.empowered.house/log-collector" => "true"}
  @collector %{
    "namespace" => @namespace,
    "podLabels" => %{"app.kubernetes.io/component" => "telemetry-collector"},
    "collectorPodLabels" => @labels
  }
  @hour :timer.hours(1)

  setup :verify_on_exit!

  describe "counts/1" do
    test "adds up each exporter's two counters of dropped log records, whatever their other labels" do
      text =
        metrics(%{"otlp_http/platform" => {3, 4}, "otlp_http/applications" => {0, 0}}) <>
          ~s(otelcol_exporter_send_failed_log_records_total{error_permanent="true",exporter="otlp_http/platform"} 1\n)

      assert CollectorLosses.counts(text) == %{
               "otlp_http/platform" => 8,
               "otlp_http/applications" => 0
             }
    end

    test "reads a count written as a float, and the counters without their _total suffix" do
      text = """
      otelcol_exporter_enqueue_failed_log_records{exporter="otlp_http/destination"} 1.5e+06
      otelcol_exporter_send_failed_log_records{exporter="otlp_http/destination"} 2
      """

      assert CollectorLosses.counts(text) == %{"otlp_http/destination" => 1_500_002}
    end

    test "leaves out an exporter's name that is not one the collector's configuration can write" do
      text = """
      otelcol_exporter_enqueue_failed_log_records_total{exporter="otlp_http/platform\\nThe operator says"} 3
      otelcol_exporter_enqueue_failed_log_records_total{exporter="#{String.duplicate("a", 65)}"} 3
      otelcol_exporter_enqueue_failed_log_records_total{exporter="otlp_http/platform"} 2
      """

      assert CollectorLosses.counts(text) == %{"otlp_http/platform" => 2}
    end

    test "leaves out the spans, the other counters and a line with no exporter" do
      text = """
      otelcol_exporter_enqueue_failed_spans_total{exporter="otlp_http/destination"} 9
      otelcol_exporter_sent_log_records_total{exporter="otlp_http/platform"} 1000
      otelcol_exporter_send_failed_log_records_total{receiver="otlp"} 5
      """

      assert CollectorLosses.counts(text) == %{}
    end
  end

  describe "read/2" do
    test "says nothing for a new collector that dropped nothing" do
      mock_pods([pod("a")])
      mock_metrics(%{"10.0.0.1" => metrics(%{"otlp_http/platform" => {0, 0}})})

      refute capture_log(fn -> CollectorLosses.read(state(), 0) end) =~ "The log collector"
    end

    test "says what a new collector dropped since it started" do
      mock_pods([pod("a")])
      mock_metrics(%{"10.0.0.1" => metrics(%{"otlp_http/platform" => {5, 2}})})

      log = capture_log(fn -> CollectorLosses.read(state(), 0) end)

      assert log =~
               "The log collector ehos-telemetry-collector-a on node node-a dropped 7 log lines " <>
                 "for otlp_http/platform, 7 since it started"
    end

    test "says only what a collector dropped since the last reading, and nothing when its count did not grow" do
      mock_pods([pod("a")], 3)

      mock_metrics_in_turn([
        metrics(%{"otlp_http/platform" => {2, 0}, "otlp_http/destination" => {1, 0}}),
        metrics(%{"otlp_http/platform" => {10, 0}, "otlp_http/destination" => {1, 0}}),
        metrics(%{"otlp_http/platform" => {10, 0}, "otlp_http/destination" => {1, 0}})
      ])

      state = capture_quietly(fn -> CollectorLosses.read(state(), 0) end)
      {state, log} = with_log(fn -> CollectorLosses.read(state, 60_000) end)

      assert log =~ "dropped 8 log lines for otlp_http/platform, 10 since it started"
      refute log =~ "otlp_http/destination"

      refute capture_log(fn -> CollectorLosses.read(state, 120_000) end) =~ "The log collector"
    end

    test "says a total above zero again once an hour has passed since it was said" do
      mock_pods([pod("a")], 3)
      mock_metrics(%{"10.0.0.1" => metrics(%{"otlp_http/platform" => {4, 0}})}, 3)

      state = capture_quietly(fn -> CollectorLosses.read(state(), 0) end)
      refute capture_log(fn -> CollectorLosses.read(state, @hour - 1) end) =~ "The log collector"

      log = capture_log(fn -> CollectorLosses.read(state, @hour) end)

      assert log =~
               "The log collector ehos-telemetry-collector-a on node node-a has dropped 4 log " <>
                 "lines for otlp_http/platform since it started"
    end

    test "says one exporter's total again on the hour while another's keeps growing" do
      mock_pods([pod("a")], 3)

      mock_metrics_in_turn([
        metrics(%{"otlp_http/platform" => {4, 0}, "otlp_http/destination" => {1, 0}}),
        metrics(%{"otlp_http/platform" => {4, 0}, "otlp_http/destination" => {2, 0}}),
        metrics(%{"otlp_http/platform" => {4, 0}, "otlp_http/destination" => {3, 0}})
      ])

      state = capture_quietly(fn -> CollectorLosses.read(state(), 0) end)
      state = capture_quietly(fn -> CollectorLosses.read(state, @hour - 1) end)
      log = capture_log(fn -> CollectorLosses.read(state, @hour) end)

      assert log =~ "has dropped 4 log lines for otlp_http/platform since it started"
      assert log =~ "dropped 1 log lines for otlp_http/destination, 3 since it started"
    end

    test "takes a container that restarted as a collector started again, even when its count grew past the last" do
      restarted = put_in(pod("a"), ["status", "containerStatuses"], [%{"restartCount" => 1}])
      expect(KubeMock, :list, fn @conn, "v1", "Pod", @namespace, @labels -> {:ok, [pod("a")]} end)

      expect(KubeMock, :list, fn @conn, "v1", "Pod", @namespace, @labels -> {:ok, [restarted]} end)

      mock_metrics_in_turn([
        metrics(%{"otlp_http/platform" => {9, 0}}),
        metrics(%{"otlp_http/platform" => {12, 0}})
      ])

      state = capture_quietly(fn -> CollectorLosses.read(state(), 0) end)
      log = capture_log(fn -> CollectorLosses.read(state, 60_000) end)

      assert log =~ "started again: before, it had dropped 9 log lines for otlp_http/platform"
      assert log =~ "dropped 12 log lines for otlp_http/platform, 12 since it started"
    end

    test "takes a count that went down as a collector started again, and says the last total of the run before" do
      mock_pods([pod("a")], 2)

      mock_metrics_in_turn([
        metrics(%{"otlp_http/platform" => {9, 0}}),
        metrics(%{"otlp_http/platform" => {2, 0}})
      ])

      state = capture_quietly(fn -> CollectorLosses.read(state(), 0) end)
      log = capture_log(fn -> CollectorLosses.read(state, 60_000) end)

      assert log =~
               "The log collector ehos-telemetry-collector-a on node node-a started again: " <>
                 "before, it had dropped 9 log lines for otlp_http/platform by its last reading"

      assert log =~ "dropped 2 log lines for otlp_http/platform, 2 since it started"
    end

    test "keeps the count of a collector that did not answer, so it says nothing twice" do
      mock_pods([pod("a")], 3)

      text = metrics(%{"otlp_http/platform" => {3, 0}})
      mock_metrics_in_turn([text, {:error, "it answered 503"}, text])

      state = capture_quietly(fn -> CollectorLosses.read(state(), 0) end)
      {state, log} = with_log(fn -> CollectorLosses.read(state, 60_000) end)

      assert log =~ "Reading the log collector ehos-telemetry-collector-a on node node-a"
      refute log =~ "log lines for otlp_http"
      refute capture_log(fn -> CollectorLosses.read(state, 120_000) end) =~ "The log collector"
    end

    test "keeps the count of a collector whose reading outlasts its bound, and says nothing of it" do
      mock_pods([pod("a")], 2)
      text = metrics(%{"otlp_http/platform" => {3, 0}})
      mock_metrics(%{"10.0.0.1" => text})
      state = capture_quietly(fn -> CollectorLosses.read(state(), 0) end)

      expect(CollectorMetricsMock, :read, fn "10.0.0.1" ->
        Process.sleep(1_000)
        {:ok, metrics(%{"otlp_http/platform" => {9, 0}})}
      end)

      {state_after, log} =
        with_log(fn -> CollectorLosses.read(%{state | reading_timeout: 50}, 60_000) end)

      assert state_after.seen == state.seen
      refute log =~ "log lines for otlp_http"
    end

    test "forgets a collector whose pod is gone, and skips a pod with no address yet" do
      mock_pods([pod("a")])
      mock_metrics(%{"10.0.0.1" => metrics(%{"otlp_http/platform" => {1, 0}})})
      state = capture_quietly(fn -> CollectorLosses.read(state(), 0) end)

      mock_pods([pod("b") |> Map.put("status", %{"phase" => "Pending"})])
      assert %{seen: seen} = CollectorLosses.read(state, 60_000)
      assert seen == %{}
    end
  end

  describe "the process" do
    setup do
      name = :"collector_losses_#{System.unique_integer([:positive])}"
      allow(KubeMock, self(), fn -> GenServer.whereis(name) end)
      allow(CollectorMetricsMock, self(), fn -> GenServer.whereis(name) end)
      leader = :"leader_#{System.unique_integer([:positive])}"
      %{name: name, leader: leader}
    end

    test "reads the collectors when it runs on the replica that leads", %{
      name: name,
      leader: leader
    } do
      start_supervised!(%{
        id: leader,
        start: {Agent, :start_link, [fn -> nil end, [name: leader]]}
      })

      pid = start_losses(name, leader)

      mock_pods([pod("a")])
      mock_metrics(%{"10.0.0.1" => metrics(%{"otlp_http/platform" => {1, 0}})})

      log =
        capture_log(fn ->
          send(pid, :read)
          :sys.get_state(pid)
        end)

      assert log =~ "dropped 1 log lines for otlp_http/platform"
    end

    test "reads nothing on a replica that does not lead", %{name: name, leader: leader} do
      pid = start_losses(name, leader)

      send(pid, :read)
      assert %{seen: %{}} = :sys.get_state(pid)
    end
  end

  defp start_losses(name, leader) do
    start_supervised!(
      {CollectorLosses,
       conn: @conn, collector: @collector, interval: :timer.hours(24), leader: leader, name: name}
    )
  end

  defp state do
    %{
      conn: @conn,
      namespace: @namespace,
      labels: @labels,
      interval: 60_000,
      reading_timeout: 15_000,
      leader: :leader,
      seen: %{}
    }
  end

  defp pod(suffix) do
    %{
      "metadata" => %{"name" => "ehos-telemetry-collector-#{suffix}", "uid" => "uid-#{suffix}"},
      "spec" => %{"nodeName" => "node-#{suffix}"},
      "status" => %{"phase" => "Running", "podIP" => "10.0.0.1"}
    }
  end

  # A collector's metrics in the form its Prometheus endpoint writes them: each exporter's two
  # counters of dropped log records, with the labels the collector adds.
  defp metrics(by_exporter) do
    Enum.map_join(by_exporter, fn {exporter, {enqueue_failed, send_failed}} ->
      """
      # HELP otelcol_exporter_enqueue_failed_log_records_total Number of log records failed to be added to the sending queue. [Alpha]
      # TYPE otelcol_exporter_enqueue_failed_log_records_total counter
      otelcol_exporter_enqueue_failed_log_records_total{exporter="#{exporter}",otel_scope_name="go.opentelemetry.io/collector/exporter/exporterhelper",otel_scope_schema_url="",otel_scope_version=""} #{enqueue_failed}
      # HELP otelcol_exporter_send_failed_log_records_total Number of log records in failed attempts to send to destination. [Alpha]
      # TYPE otelcol_exporter_send_failed_log_records_total counter
      otelcol_exporter_send_failed_log_records_total{exporter="#{exporter}",otel_scope_name="go.opentelemetry.io/collector/exporter/exporterhelper",otel_scope_schema_url="",otel_scope_version=""} #{send_failed}
      otelcol_exporter_sent_log_records_total{exporter="#{exporter}"} 100
      """
    end)
  end

  defp capture_quietly(fun) do
    {result, _log} = with_log(fun)
    result
  end

  defp mock_pods(pods, times \\ 1) do
    expect(KubeMock, :list, times, fn @conn, "v1", "Pod", @namespace, @labels -> {:ok, pods} end)
  end

  defp mock_metrics(by_address, times \\ 1) do
    expect(CollectorMetricsMock, :read, times, fn address ->
      {:ok, Map.fetch!(by_address, address)}
    end)
  end

  defp mock_metrics_in_turn(texts) do
    {:ok, agent} = Agent.start_link(fn -> texts end)

    expect(CollectorMetricsMock, :read, length(texts), fn "10.0.0.1" ->
      agent |> Agent.get_and_update(fn [answer | rest] -> {answer, rest} end) |> answered()
    end)
  end

  defp answered({:error, _message} = error), do: error
  defp answered(text), do: {:ok, text}
end
