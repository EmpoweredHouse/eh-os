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
  # Each line is one no other test writes, from a pod the test makes in ehos-system, asked for in
  # EHOS's tenant (D-94) through a port forward, with the password the chart generated.
  use Ehos.ClusterCase, async: false, tier: :cluster_failover

  @moduletag timeout: :timer.minutes(10)

  @store "ehos-telemetry-store"
  @collector ["-n", "ehos-system", "daemonset/ehos-telemetry-collector"]
  # EHOS's tenant (D-94).
  @platform "2"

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
      kubectl!(
        ["patch" | @collector] ++
          [
            "-p",
            ~s({"spec":{"template":{"spec":{"nodeSelector":{"ehos.empowered.house/telemetry-test":"stopped"}}}}})
          ]
      )

      for component <- ["telemetry-store", "telemetry-collector"] do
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
        kubectl(
          ["patch" | @collector] ++
            ["-p", ~s({"spec":{"template":{"spec":{"nodeSelector":null}}}})]
        )

      scaled = kubectl(["scale", "--replicas=1" | store])
      assert {_output, 0} = patched
      assert {_output, 0} = scaled
      kubectl!(["rollout", "status", "--timeout=2m" | store])
      kubectl!(["rollout", "status", "--timeout=2m" | @collector])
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

  defp await_lines(marker) do
    await("the line #{marker} did not reach tenant #{@platform}", 60, fn ->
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
          auth: {:basic, "ehos:" <> password()},
          decode_body: false,
          retry: false
        )

      body |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)
    end)
  end

  defp password do
    kubectl!(["-n", namespace(), "get", "secret", @store, "-o", "jsonpath={.data.password}"])
    |> last_line()
    |> Base.decode64!()
  end
end
