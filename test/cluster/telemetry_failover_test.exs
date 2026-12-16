defmodule Ehos.Cluster.TelemetryFailoverTest do
  # FM-10 on the local cluster (D-93's confirmation, #495): losing telemetry loses nothing else.
  # With the collector and the store stopped, EHOS answers and ledger, which logs and sends traces
  # to the stopped collector, decides and commits; once they are back, the collector carries on
  # where it stopped (#430), so a line written meanwhile is collected, and one it had read before
  # is not read again.
  #
  # In the tier `cluster_failover` (D-183): it scales the store to zero and moves the collector off
  # every node. Split from telemetry_test.exs, which keeps how lines are collected, attributed and
  # read. Not async: no other module may run while EHOS's telemetry is stopped, and the store and
  # the collector are back, ready, before the next.
  #
  # With the store stopped 10 minutes and the collector killed meanwhile, a line the collector had
  # read reaches the store after, from its queue on the node's disk (D-238), and the operator reads
  # the collector's own metrics through the network rules.
  #
  # Each line is one no other test writes, from a pod the test makes in ehos-system, asked for in
  # EHOS's tenant (D-94) through a port forward to the store that keeps it (D-233), which checks no
  # password (D-232).
  use Ehos.ClusterCase, async: false, tier: :cluster_failover

  alias Ehos.Operator.CollectorLosses

  # The second test keeps the store stopped 10 minutes.
  @moduletag timeout: :timer.minutes(25)

  # The store of EHOS's own lines, which the test stops (D-233).
  @store "ehos-telemetry-platform-store"
  @store_pods "app.kubernetes.io/component=telemetry-platform-store"
  # The collector of EHOS's own lines (D-246), which the tests stop and kill, and the applications'
  # one, which the first test stops too, as ledger sends its traces there.
  @collector ["-n", "ehos-system", "daemonset/ehos-telemetry-platform-collector"]
  @collectors [
    "daemonset/ehos-telemetry-platform-collector",
    "daemonset/ehos-telemetry-collector"
  ]
  # EHOS's tenant (D-94).
  @platform "2"
  @collector_pods "app.kubernetes.io/component=telemetry-platform-collector"
  # How long the second test keeps the store stopped (D-238's confirmation).
  @outage :timer.minutes(10)

  setup_all do
    kubectl!(["rollout", "status", "--timeout=2m" | @collector])
    kubectl!(["-n", namespace(), "rollout", "status", "deployment/#{@store}", "--timeout=2m"])
    :ok
  end

  @tag :tmp_dir
  @tag evidence: "FM-10"
  test "with the collector and the store stopped, EHOS answers, ledger commits, and what was written meanwhile is collected after",
       %{tmp_dir: dir} do
    %{clerk: clerk} = Ehos.FirstDeployment.deploy!()
    store = ["-n", namespace(), "deployment/#{@store}"]
    before = marker()
    writer!(~s(echo "#{before}"), %{}, dir)
    assert [_line] = await_lines(before)
    meanwhile = marker()

    # Stopped inside the `try`, so a stop that fails part way is still put back.
    try do
      kubectl!(["scale", "--replicas=0" | store])
      # A DaemonSet has no replicas: a node selector no node matches stops its pods.
      for collector <- @collectors do
        kubectl!([
          "-n",
          "ehos-system",
          "patch",
          collector,
          "-p",
          ~s({"spec":{"template":{"spec":{"nodeSelector":{"ehos.empowered.house/telemetry-test":"stopped"}}}}})
        ])
      end

      for component <- [
            "telemetry-platform-store",
            "telemetry-platform-collector",
            "telemetry-collector"
          ] do
        kubectl!([
          "-n",
          namespace(),
          "wait",
          "--for=delete",
          "pod",
          "-l",
          "app.kubernetes.io/component=#{component}",
          "--timeout=2m"
        ])
      end

      for _second <- 1..5 do
        assert %Req.Response{status: 200} = get("/.well-known/jwks.json")
        assert %Req.Response{status: 200} = get("/")
        Process.sleep(1_000)
      end

      # ledger, which logs and sends traces to the stopped collector, decides and commits.
      assert {200, %{"events" => [%{"type" => "entries.recorded"}]}} =
               Ehos.FirstDeployment.record_entry(clerk["token"])

      writer!(~s(echo "#{meanwhile}"), %{"telemetry-test" => "meanwhile"}, dir)
      # Written to its file before the collector comes back.
      await("the writer did not write", 30, fn ->
        kubectl(["-n", namespace(), "logs", "-l", "telemetry-test=meanwhile"]) |> elem(0) =~
          meanwhile
      end)
    after
      # Each part is put back whatever became of the other, and whether or not it was stopped:
      # a merge patch's null removes the selector, and does nothing where there is none. Each is
      # checked after both ran: a stopped part's rollout reports success with nothing to roll out.
      patched =
        for collector <- @collectors,
            do:
              kubectl([
                "-n",
                "ehos-system",
                "patch",
                collector,
                "-p",
                ~s({"spec":{"template":{"spec":{"nodeSelector":null}}}})
              ])

      scaled = kubectl(["scale", "--replicas=1" | store])
      assert Enum.all?(patched, &match?({_output, 0}, &1)), inspect(patched)
      assert {_output, 0} = scaled
      kubectl!(["rollout", "status", "--timeout=2m" | store])

      for collector <- @collectors,
          do: kubectl!(["-n", "ehos-system", "rollout", "status", "--timeout=2m", collector])
    end

    assert [_line] = await_lines(meanwhile)
    # Read before the stop, from a file still on the node: once, not again from its start.
    assert [_line] = lines(before)

    marker = marker()
    writer!(~s(echo "#{marker}"), %{}, dir)
    assert [_line] = await_lines(marker)
    # Collected after everything a full re-read would have sent: still once.
    assert [_line] = lines(before)
  end

  @tag :tmp_dir
  @tag evidence: "FM-10"
  test "with the store stopped 10 minutes and the collector killed, a line the collector had read reaches the store from its queue on the node",
       %{tmp_dir: dir} do
    store = ["-n", namespace(), "deployment/#{@store}"]
    marker = marker()

    node =
      try do
        kubectl!(["scale", "--replicas=0" | store])

        kubectl!(
          ["-n", namespace(), "wait", "--for=delete", "pod"] ++
            ["-l", @store_pods, "--timeout=2m"]
        )

        # The outage starts once the store's pod is gone.
        stopped = System.monotonic_time(:millisecond)

        pod = writer!(~s(echo "#{marker}"), %{"telemetry-test" => "queued"}, dir)

        await("the writer did not write", 30, fn ->
          kubectl(["-n", namespace(), "logs", pod]) |> elem(0) =~ marker
        end)

        node =
          kubectl!(["-n", namespace(), "get", "pod", pod, "-o", "jsonpath={.spec.nodeName}"])
          |> last_line()

        # The collector reads a file every 200 ms and hands each line to its queue at once; this
        # leaves it time on a busy node. The queue holds every line of EHOS's own from the node
        # while the store is down, so this shows the queue fills, not that it holds the marker:
        # the line reaching the store at the end shows that.
        Process.sleep(15_000)
        assert_queued(node)

        # Its file goes with the pod: from here, only the collector's queue holds the line.
        kubectl!(["-n", namespace(), "delete", "pod", pod, "--wait=true", "--timeout=1m"])

        # Its pod deleted at once: the kubelet stops it with its shortest grace, and what it had
        # queued is on the node's disk. A crash with the queue's file half written is not tried.
        # Its last lines go with it, so they are kept for a failure after.
        stopped_lines = collector_lines(node)

        kubectl!(
          ["-n", namespace(), "delete", "pod", "-l", @collector_pods] ++
            ["--grace-period=0", "--force"]
        )

        await_collector_ready(node)
        # The new collector found the queue on the node, still waiting for the store. It started
        # while the store was down, and a store that is down makes it drop nothing: its lines wait.
        assert_queued(node, "--- before it was stopped:\n" <> stopped_lines, :none)

        Process.sleep(max(@outage - (System.monotonic_time(:millisecond) - stopped), 0))
        node
      after
        scaled = kubectl(["scale", "--replicas=1" | store])
        assert {_output, 0} = scaled
        kubectl!(["rollout", "status", "--timeout=2m" | store])
      end

    # At least once: a line sent just before the stop can be sent again (D-238).
    try do
      assert [_ | _] = await_lines(marker, 120)
    rescue
      error in ExUnit.AssertionError ->
        flunk(Exception.message(error) <> "\n" <> collector_lines(node))
    end
  end

  # With `drops: :none`, the collector must also have dropped no line since it started.
  defp assert_queued(node, earlier \\ "", drops \\ :any) do
    {bytes, dropped} =
      try do
        queued(node)
      rescue
        error -> flunk(Exception.message(error) <> "\n" <> earlier <> collector_lines(node))
      end

    if bytes <= 0,
      do: flunk("the collector's queue is empty\n" <> earlier <> collector_lines(node))

    if drops == :none and dropped != 0,
      do: flunk("the collector dropped #{dropped} lines\n" <> earlier <> collector_lines(node))
  end

  # Waits until a collector on `node` is Ready, so its metrics answer: a DaemonSet's rollout status
  # can still count the pod just deleted. Fails after `seconds` with the state of each collector
  # pod on the node.
  defp await_collector_ready(node, seconds \\ 120) do
    states =
      Enum.reduce_while(1..seconds, "", fn attempt, _last ->
        if attempt > 1, do: Process.sleep(1_000)

        {output, _status} =
          kubectl(
            ["-n", namespace(), "get", "pods", "-l", @collector_pods] ++
              ["--field-selector", "spec.nodeName=#{node}", "-o"] ++
              [
                ~s|jsonpath={range .items[*]}{.metadata.name}={.metadata.deletionTimestamp}=| <>
                  ~s|{.status.conditions[?(@.type=="Ready")].status};{end}|
              ]
          )

        states = last_line(output)

        ready? =
          states
          |> String.split(";", trim: true)
          |> Enum.any?(&match?([_pod, "", "True"], String.split(&1, "=")))

        if ready?, do: {:halt, :ready}, else: {:cont, states}
      end)

    if states != :ready,
      do: flunk("no collector on #{node} was Ready within #{seconds} s: #{inspect(states)}")
  end

  # What a failure prints: the last lines of the collector on `node`, or why kubectl could not
  # give them. Its lines hold no credential: the chart's collector logs none.
  defp collector_lines(node) do
    {pods, _status} =
      kubectl(
        ["-n", namespace(), "get", "pods", "-l", @collector_pods] ++
          ["--field-selector", "spec.nodeName=#{node}"] ++
          ["-o", "jsonpath={.items[*].metadata.name}"]
      )

    for pod <- pods |> last_line() |> String.split(), into: "" do
      {output, _status} = kubectl(["-n", namespace(), "logs", pod, "--tail=50"])
      "--- the collector #{pod}:\n" <> redacted(output) <> "\n"
    end
  end

  # The bytes the platform exporter of the collector on `node` holds in its queue, and the lines it
  # dropped since it started, from the collector's own metrics, read from the operator's pod as the
  # operator reads them: through the network rules that let only the operator reach them. That the
  # counters' names and labels are the ones the operator reads is the unit test's, from a sample in
  # the form these metrics take (test/ehos/operator/collector_losses_test.exs).
  defp queued(node) do
    address =
      kubectl!(
        ["-n", namespace(), "get", "pods", "-l", @collector_pods] ++
          ["--field-selector", "spec.nodeName=#{node},status.phase=Running"] ++
          ["-o", "jsonpath={.items[0].status.podIP}"]
      )
      |> last_line()

    text =
      operator_eval!("""
      {:ok, _apps} = Application.ensure_all_started(:req)

      case Ehos.Operator.CollectorMetricsImpl.read(#{inspect(address)}) do
        {:ok, text} -> IO.write(text)
        {:error, message} -> raise "reading the collector: " <> message
      end
      """)

    assert [[_line, labels, value]] =
             Regex.scan(
               ~r/^otelcol_exporter_queue_size\{([^}]*exporter="otlp_http\/platform"[^}]*)\}\s+(\S+)/m,
               text
             )

    # The operator's reading takes the exporter's name from the labels the collector writes.
    assert CollectorLosses.counts("otelcol_exporter_send_failed_log_records_total{#{labels}} 1\n") ==
             %{"otlp_http/platform" => 1}

    # The counters of dropped lines show only once they count one, so none is a count of zero.
    {bytes, ""} = Float.parse(value)
    {bytes, Map.get(CollectorLosses.counts(text), "otlp_http/platform", 0)}
  end

  defp marker, do: "telemetry-test-#{System.unique_integer([:positive])}-#{System.os_time()}"

  # A pod in ehos-system running EHOS's own image, restricted, that runs `script` and then waits,
  # so its log file stays on the node until the collector has read it. It is deleted when the test
  # ends.
  defp writer!(script, labels, dir) do
    pod = "telemetry-writer-#{System.unique_integer([:positive])}"

    image =
      kubectl!([
        "-n",
        namespace(),
        "get",
        "deployment",
        "ehos-operator",
        "-o",
        "jsonpath={.spec.template.spec.containers[0].image}"
      ])
      |> last_line()

    manifest = %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{"name" => pod, "labels" => labels},
      "spec" => %{
        "restartPolicy" => "Never",
        # Gone at once when deleted: its `sleep` takes no SIGTERM, and later tests list the pods of
        # ehos-system, where it runs.
        "terminationGracePeriodSeconds" => 0,
        "automountServiceAccountToken" => false,
        "securityContext" => %{
          "runAsNonRoot" => true,
          "runAsUser" => 65_534,
          "seccompProfile" => %{"type" => "RuntimeDefault"}
        },
        "containers" => [
          %{
            "name" => "writer",
            "image" => image,
            "command" => ["bash", "-c", script <> "; sleep 600"],
            "securityContext" => %{
              "allowPrivilegeEscalation" => false,
              "capabilities" => %{"drop" => ["ALL"]}
            }
          }
        ]
      }
    }

    kubectl!(["-n", namespace(), "create", "-f", write!(manifest, dir)])
    on_exit(fn -> kubectl(["-n", namespace(), "delete", "pod", pod, "--wait=false"]) end)
    pod
  end

  defp await_lines(marker, seconds \\ 60) do
    await("the line #{marker} did not reach tenant #{@platform}", seconds, fn ->
      case lines(marker) do
        [] -> nil
        found -> found
      end
    end)
  end

  # The lines holding `marker` as a whole word in EHOS's tenant, each a map of its fields.
  defp lines(marker) do
    with_port_forward(namespace(), "service/#{@store}", 9428, fn port ->
      %Req.Response{status: 200, body: body} =
        Req.get!("http://127.0.0.1:#{port}/select/logsql/query",
          params: [query: ~s("#{marker}"), limit: 10],
          headers: [{"accountid", @platform}, {"projectid", "0"}],
          decode_body: false,
          retry: false
        )

      body |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)
    end)
  end
end
