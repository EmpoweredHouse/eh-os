defmodule Ehos.Cluster.TelemetryTest do
  # Stage 15, step 2 (#428): the collector reads what pods write, keeps EHOS's own and the
  # operator's pods' lines, attributes each from its pod, and VictoriaLogs keeps them in two
  # tenants, neither the default one a query without headers falls into (D-93, D-94). With both
  # stopped, EHOS keeps answering (FM-10).
  #
  # Each test writes a line no other test writes, from a pod it makes, and asks the store for it
  # through a port forward, with the password the chart generated.
  #
  # Not async: the last test stops the collector and the store.
  use Ehos.ClusterCase, async: false

  @moduletag timeout: :timer.minutes(10)

  @store "ehos-telemetry-store"
  @collector ["-n", "ehos-system", "daemonset/ehos-telemetry-collector"]

  # The tenants of D-94: the applications', EHOS's, and the default, where nobody writes.
  @applications "1"
  @platform "2"
  @default "0"

  setup_all do
    kubectl!(["rollout", "status", "--timeout=2m" | @collector])
    kubectl!(["-n", namespace(), "rollout", "status", "deployment/#{@store}", "--timeout=2m"])
    :ok
  end

  @tag :tmp_dir
  test "a line written in ehos-system is kept in EHOS's tenant, and outlives its pod", %{
    tmp_dir: dir
  } do
    marker = marker()
    pod = writer!(namespace(), ~s(echo "#{marker}"), %{}, dir)

    assert [line] = await_lines(@platform, marker)
    assert line["ehos.application"] == "ehos"
    assert line["k8s.namespace.name"] == namespace()

    kubectl!(["-n", namespace(), "delete", "pod", pod, "--wait=true"])
    assert [_line] = lines(@platform, marker)
    assert lines(@applications, marker) == []
    assert lines(@default, marker) == []
  end

  @tag :tmp_dir
  test "a line from a pod the operator labelled is its application's, with its claims dropped", %{
    tmp_dir: dir
  } do
    ns = scratch_namespace!()
    marker = marker()

    labels = %{
      "app.kubernetes.io/managed-by" => "ehos-operator",
      "ehos.empowered.house/application" => "telemetry-test",
      "ehos.empowered.house/environment" => ns
    }

    # A JSON line, as the template writes, carrying a credential and a claim to be someone else.
    json =
      Jason.encode!(%{
        "message" => marker,
        "authorization" => "Bearer telemetry-test",
        "service.name" => "someone-else",
        "ehos.application" => "someone-else"
      })

    writer!(ns, "echo '#{json}'", labels, dir)

    assert [line] = await_lines(@applications, marker)
    assert line["ehos.application"] == "telemetry-test"
    assert line["ehos.environment"] == ns
    assert line["service.name"] == "telemetry-test"
    # The body is the message, so the raw line's credential is gone with the attribute (#425).
    assert line["_msg"] == marker
    refute Jason.encode!(line) =~ "Bearer"
    assert lines(@platform, marker) == []
  end

  @tag :tmp_dir
  test "a pod that is neither EHOS's nor the operator's is dropped", %{tmp_dir: dir} do
    ns = scratch_namespace!()
    dropped = marker()
    kept = marker()

    writer!(ns, ~s(echo "#{dropped}"), %{}, dir)
    # Written after it, and read by the same collector: once this is kept, the other was read.
    writer!(namespace(), ~s(sleep 2; echo "#{kept}"), %{}, dir)

    assert [_line] = await_lines(@platform, kept)

    for tenant <- [@applications, @platform, @default],
        do: assert(lines(tenant, dropped) == [])
  end

  test "the store refuses a query without its password" do
    with_store(fn port ->
      assert %Req.Response{status: 401} =
               Req.get!("http://127.0.0.1:#{port}/select/logsql/query",
                 params: [query: "*"],
                 retry: false
               )
    end)
  end

  # FM-10: losing telemetry loses nothing else.
  @tag :tmp_dir
  test "with the collector and the store stopped, EHOS answers, and collection resumes after", %{
    tmp_dir: dir
  } do
    store = ["-n", namespace(), "deployment/#{@store}"]
    kubectl!(["scale", "--replicas=0" | store])
    # A DaemonSet has no replicas: a node selector no node matches stops its pods.
    kubectl!(
      ["patch" | @collector] ++
        [
          "-p",
          ~s({"spec":{"template":{"spec":{"nodeSelector":{"ehos.empowered.house/telemetry-test":"stopped"}}}}})
        ]
    )

    try do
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
    after
      kubectl!(
        ["patch" | @collector] ++
          ["--type=json", "-p", ~s([{"op":"remove","path":"/spec/template/spec/nodeSelector"}])]
      )

      kubectl!(["scale", "--replicas=1" | store])
      kubectl!(["rollout", "status", "--timeout=2m" | store])
      kubectl!(["rollout", "status", "--timeout=2m" | @collector])
    end

    marker = marker()
    writer!(namespace(), ~s(echo "#{marker}"), %{}, dir)
    assert [_line] = await_lines(@platform, marker)
  end

  defp marker, do: "telemetry-test-#{System.unique_integer([:positive])}-#{System.os_time()}"

  defp scratch_namespace! do
    ns = "cluster-test-telemetry-#{System.unique_integer([:positive])}"
    kubectl!(["create", "namespace", ns])
    on_exit(fn -> kubectl(["delete", "namespace", ns, "--wait=false"]) end)
    ns
  end

  # A pod running EHOS's own image, restricted, that runs `script` and then waits, so its log file
  # stays on the node until the collector has read it. It is deleted when the test ends.
  defp writer!(ns, script, labels, dir) do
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

    pod = "telemetry-writer-#{System.unique_integer([:positive])}"

    manifest = %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{"name" => pod, "labels" => labels},
      "spec" => %{
        "restartPolicy" => "Never",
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

    # A new namespace's default service account appears a moment after it.
    await("the writer could not be created in #{ns}", 20, fn ->
      match?({_output, 0}, kubectl(["-n", ns, "create", "-f", path]))
    end)

    on_exit(fn -> kubectl(["-n", ns, "delete", "pod", pod, "--wait=false"]) end)
    pod
  end

  defp await_lines(tenant, marker) do
    await("the line #{marker} did not reach tenant #{tenant}", 60, fn ->
      case lines(tenant, marker) do
        [] -> nil
        found -> found
      end
    end)
  end

  # The lines holding `marker` as a whole word in `tenant`, each a map of its fields. `@default`
  # sends no tenant headers, as a query that forgets them would.
  defp lines(tenant, marker) do
    headers = if tenant == @default, do: [], else: [{"accountid", tenant}, {"projectid", "0"}]

    with_store(fn port ->
      %Req.Response{status: 200, body: body} =
        Req.get!("http://127.0.0.1:#{port}/select/logsql/query",
          params: [query: ~s("#{marker}"), limit: 10],
          headers: headers,
          auth: {:basic, "ehos:" <> password()},
          decode_body: false,
          retry: false
        )

      body |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)
    end)
  end

  defp with_store(fun), do: with_port_forward(namespace(), "service/#{@store}", 9428, fun)

  defp password do
    kubectl!(["-n", namespace(), "get", "secret", @store, "-o", "jsonpath={.data.password}"])
    |> last_line()
    |> Base.decode64!()
  end
end
