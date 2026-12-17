defmodule Ehos.Cluster.TelemetryFloodTest do
  # D-233, the plan "logs and audit as evidence", "A flood evicts nothing" (#2443): EHOS's own
  # lines, OpenBao's audit among them, are kept in a store of their own, which drops its days by its
  # own size alone. A workload that writes as much as it can fills the applications' store, and
  # pushes its oldest days out of it, never EHOS's.
  #
  # That a store drops its old days by its own size alone is telemetry_eviction_test.exs's, in the
  # failover tier, since it upgrades the release. The routes are telemetry_test.exs's.
  use Ehos.ClusterCase, async: false

  import Ehos.ClusterTelemetryStores, only: [await_count: 4, count: 3, state: 0]

  @moduletag timeout: :timer.minutes(20)

  @store Ehos.ClusterTelemetryStores.applications_store()
  @platform_store Ehos.ClusterTelemetryStores.platform_store()
  @collector ["-n", "ehos-system", "daemonset/ehos-telemetry-collector"]
  @collector_host "ehos-telemetry-collector.ehos-system.svc.cluster.local"

  # The tenants of D-94.
  @applications "1"
  @platform "2"

  setup_all do
    kubectl!(["rollout", "status", "--timeout=2m" | @collector])

    kubectl!(
      ["-n", "ehos-system", "rollout", "status", "--timeout=2m"] ++
        ["daemonset/ehos-telemetry-platform-collector"]
    )

    for store <- [@store, @platform_store],
        do:
          kubectl!([
            "-n",
            namespace(),
            "rollout",
            "status",
            "deployment/#{store}",
            "--timeout=2m"
          ])

    environment = "cluster-test-flood-#{System.unique_integer([:positive])}"
    dir = Path.join(System.tmp_dir!(), environment)
    File.mkdir_p!(dir)

    kubectl!([
      "--as",
      service_account("governance"),
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(environment(environment), dir)
    ])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])
      File.rm_rf!(dir)
    end)

    env_namespace = "ehos-env-#{environment}"
    await_operator_rights(env_namespace)
    %{env_namespace: env_namespace}
  end

  # One workload writes as fast as one shell can. EHOS's line from before the flood, and one written
  # while it runs, are read through the API; the flood is in the applications' store alone.
  @tag :tmp_dir
  @tag evidence: "D-233"
  test "a flood from one workload lands in the applications' store, and EHOS's lines are still read",
       %{tmp_dir: dir, env_namespace: env_namespace} do
    _deployed = Ehos.FirstDeployment.deploy!()
    before = marker()
    writer!(namespace(), ~s[echo "#{before}"], %{}, dir)

    await_count(
      "EHOS's line did not reach its store",
      60,
      {@platform_store, @platform, before},
      &(&1 == 1)
    )

    # 50 000 lines of about 250 bytes, about 12 MiB, past the 10 MiB at which the kubelet rotates
    # the file.
    flood = marker()
    padding = String.duplicate("x", 200)
    lines = 50_000

    writer!(
      env_namespace,
      ~s[for i in $(seq 1 #{lines}); do echo "#{flood} $i #{padding}"; done],
      operator_labels("telemetry-flood"),
      dir
    )

    during = marker()
    writer!(namespace(), ~s[sleep 2; echo "#{during}"], %{}, dir)

    await_count(
      "the flood did not reach the applications' store whole",
      300,
      {@store, @applications, flood},
      &(&1 == lines)
    )

    await_count(
      "EHOS's line written during the flood did not reach its store",
      60,
      {@platform_store, @platform, during},
      &(&1 == 1)
    )

    assert count(@platform_store, @platform, flood) == 0
    assert count(@platform_store, @applications, flood) == 0

    %{"token" => token} =
      governance_eval!("test/support/cluster/telemetry_reader.exs", "TELEMETRY_READER",
        run: System.system_time(:microsecond),
        role: "ehos.platform_operator"
      )

    for marker <- [before, during] do
      {:ok, response} =
        request(
          "/api/v1/platform/logs?" <> URI.encode_query(%{"grep" => marker, "since" => "1h"}),
          headers: [{"authorization", "Bearer #{token}"}]
        )

      assert %{status: 200, body: %{"lines" => [line]}} = response, marker
      assert line["fields"]["ehos.application"] == "ehos"
    end
  end

  # D-246 (#458): one workload sends over OTLP as much as it can, from 8 connections at once, in
  # requests of about 1 MiB, and writes to its file between them, until the test ends. Once the
  # collector has taken one of its requests, EHOS's line written during the flood reaches its store
  # within a minute, and EHOS's own collector does not restart: the flood reaches only the
  # applications' collector. Another application's line, and the flood's OTLP, reach their store
  # too, if late. A request in a compression other than gzip is refused before it is read.
  @tag :tmp_dir
  @tag evidence: "D-246"
  test "a flood over OTLP and files from one workload leaves another application's lines and EHOS's collected",
       %{tmp_dir: dir, env_namespace: env_namespace} do
    restarts = platform_collector_restarts()
    flood = marker()
    flood_file = marker()

    flood_pod =
      writer!(
        env_namespace,
        otlp_flood(flood, flood_file, 8),
        operator_labels("telemetry-flood"),
        dir
      )

    # The markers are written only once the flood runs and the collector has taken a request.
    await_output!(
      env_namespace,
      flood_pod,
      "#{flood_file} 200",
      "the collector took none of the flood's requests"
    )

    quiet = marker()

    quiet_pod =
      writer!(
        env_namespace,
        ~s[echo "#{quiet}"; #{zstd_post()}],
        operator_labels("telemetry-quiet"),
        dir
      )

    during = marker()
    # The minute starts before the writer's pod is made, so it holds the pod's start too, and no
    # delay of the collector hides outside it.
    written = System.monotonic_time(:millisecond)
    during_pod = writer!(namespace(), ~s[echo "#{during}"], %{}, dir)
    await_output!(namespace(), during_pod, during, "EHOS's writer did not write")

    await_count(
      "EHOS's line written during the flood did not reach its store while the flood ran",
      60,
      {@platform_store, @platform, during},
      &(&1 == 1)
    )

    # await_count tries 60 times, and each query takes time of its own.
    elapsed = System.monotonic_time(:millisecond) - written
    assert elapsed <= 60_000, "EHOS's line took #{elapsed} ms to reach its store\n" <> state()

    await_count(
      "the other application's line written during the flood did not reach its store",
      300,
      {@store, @applications, quiet},
      &(&1 == 1)
    )

    # CI's cluster has one node, so the flood and EHOS's line meet the same collectors.
    assert restarts != [], "no collector of EHOS's own runs"
    assert platform_collector_restarts() == restarts, "EHOS's collector restarted\n" <> state()

    await_count(
      "none of the flood's OTLP reached the applications' store",
      300,
      {@store, @applications, flood},
      &(&1 >= 1)
    )

    assert count(@platform_store, @platform, flood) == 0
    assert count(@platform_store, @platform, flood_file) == 0

    # The collector answered the request in zstd: its answer is the writer's output.
    await_output!(env_namespace, quiet_pod, "HTTP/1.1 ", "no answer to the zstd request")
    answer = kubectl!(["-n", env_namespace, "logs", quiet_pod])
    assert answer =~ "HTTP/1.1 400"
    assert answer =~ "unsupported Content-Encoding: zstd"
  end

  # A shell that, until its pod is deleted, sends OTLP requests of about 1 MiB carrying `marker`
  # from `connections` loops at once, and writes a line carrying `file_marker` and the status of the
  # collector's answer to its file between two requests. bash's /dev/tcp, as EHOS's image has no
  # HTTP client of its own.
  defp otlp_flood(marker, file_marker, connections) do
    """
    pad=$(head -c 1000000 /dev/zero | tr '\\0' x)
    body='{"resourceLogs":[{"scopeLogs":[{"logRecords":[{"body":{"stringValue":"#{marker} '"$pad"'"}}]}]}]}'
    send() {
      exec 3<>/dev/tcp/#{@collector_host}/4318 || return
      printf 'POST /v1/logs HTTP/1.1\\r\\nHost: #{@collector_host}\\r\\nContent-Type: application/json\\r\\nContent-Length: %d\\r\\nConnection: close\\r\\n\\r\\n%s' "${#body}" "$body" >&3
      timeout 30 head -c 12 <&3 | cut -c 10-12
      exec 3<&-
    }
    for c in $(seq 1 #{connections}); do
      ( while true; do status=$(send 2>/dev/null); echo "#{file_marker} ${status:-none} $c $RANDOM"; [ -n "$status" ] || sleep 1; done ) &
    done
    wait
    """
  end

  # A request in zstd, which the collector refuses before it reads the body.
  defp zstd_post do
    """
    exec 3<>/dev/tcp/#{@collector_host}/4318
    printf 'POST /v1/logs HTTP/1.1\\r\\nHost: #{@collector_host}\\r\\nContent-Type: application/json\\r\\nContent-Encoding: zstd\\r\\nContent-Length: 4\\r\\nConnection: close\\r\\n\\r\\nabcd' >&3
    cat <&3
    """
  end

  defp platform_collector_restarts do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "pods",
      "-l",
      "app.kubernetes.io/component=telemetry-platform-collector",
      "-o",
      "jsonpath={range .items[*]}{.metadata.uid}={.status.containerStatuses[0].restartCount} {end}"
    ])
    |> last_line()
    |> String.split()
    |> Enum.sort()
  end

  # Waits up to 60 s for `text` in the log of `pod`, and fails with `what`, the pod's state, the
  # last lines of its log, or why kubectl could not read it, and the stores' and collectors' state.
  # A writer's log holds markers and HTTP status lines, no credential.
  defp await_output!(ns, pod, text, what) do
    last =
      Enum.reduce_while(1..60, nil, fn attempt, _last ->
        if attempt > 1, do: Process.sleep(1_000)

        ns |> logs(pod) |> found(text)
      end)

    unless last == :found do
      {output, status} = last

      {phase, _status} =
        kubectl(
          ["-n", ns, "get", "pod", pod, "-o"] ++
            [
              ~s(jsonpath={.status.phase} {range .status.conditions[*]}{.type}={.status} {.reason}; {end}) <>
                ~s({range .status.containerStatuses[*]}{.state}{end})
            ]
        )

      flunk(
        "#{what}: #{pod} is #{String.trim(phase)}; kubectl logs exited #{status}:\n" <>
          (output |> redacted() |> String.split("\n") |> Enum.take(-20) |> Enum.join("\n")) <>
          "\n" <> state()
      )
    end
  end

  defp logs(ns, pod), do: kubectl(["-n", ns, "logs", pod, "--tail=200"])

  defp found({output, 0} = read, text),
    do: if(output =~ text, do: {:halt, :found}, else: {:cont, read})

  defp found(failed, _text), do: {:cont, failed}

  defp operator_labels(application),
    do: %{
      "app.kubernetes.io/managed-by" => "ehos-operator",
      "ehos.empowered.house/application" => application
    }

  defp marker, do: "telemetry-flood-#{System.unique_integer([:positive])}-#{System.os_time()}"

  # A pod running EHOS's own image, restricted, that runs `script` and then waits, so its log file
  # stays on the node until the collector has read it. It is deleted when the test ends.
  defp writer!(ns, script, labels, dir) do
    pod = "telemetry-flood-writer-#{System.unique_integer([:positive])}"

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

    path = write!(manifest, dir)

    # In an environment, a pod with an application's labels is made as the ReplicaSet controller
    # makes one; nobody else may (#454).
    as = if String.starts_with?(ns, "ehos-env-"), do: ["--as", replicaset_controller()], else: []

    Enum.reduce_while(1..20, nil, fn attempt, _last ->
      if attempt > 1, do: Process.sleep(1_000)

      case kubectl(as ++ ["-n", ns, "create", "-f", path]) do
        {_output, 0} -> {:halt, :created}
        {output, status} -> {:cont, {output, status}}
      end
    end)
    |> case do
      :created ->
        :ok

      {output, status} ->
        flunk(
          "the writer could not be created in #{ns} within 20 s: kubectl exited #{status}:\n" <>
            (output |> redacted() |> String.slice(-4_096, 4_096))
        )
    end

    on_exit(fn -> kubectl(["-n", ns, "delete", "pod", pod, "--wait=false"]) end)
    pod
  end
end
