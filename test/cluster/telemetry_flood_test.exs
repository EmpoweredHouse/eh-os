defmodule Ehos.Cluster.TelemetryFloodTest do
  # D-233, the plan "logs and audit as evidence", "A flood evicts nothing" (#2443): EHOS's own
  # lines, OpenBao's audit among them, are kept in a store of their own, which drops its days by its
  # own size alone. A workload that writes as much as it can fills the applications' store, and
  # pushes its oldest days out of it, never EHOS's.
  #
  # Not async: the second test upgrades the release, so that the applications' store keeps 1 MiB,
  # and rolls it back when it ends; a flood of gigabytes over two days would take as long as that,
  # since VictoriaLogs always keeps its last two days. Its old days are written to each store
  # itself, through a port forward, as the proxy would forward them; the routes are
  # telemetry_test.exs's.
  use Ehos.ClusterCase, async: false

  @moduletag timeout: :timer.minutes(20)

  @store "ehos-telemetry-store"
  @platform_store "ehos-telemetry-platform-store"
  @collector ["-n", "ehos-system", "daemonset/ehos-telemetry-collector"]

  # The tenants of D-94.
  @applications "1"
  @platform "2"

  setup_all do
    kubectl!(["rollout", "status", "--timeout=2m" | @collector])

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

    await("EHOS's line did not reach its store", 60, fn ->
      count(@platform_store, @platform, before) == 1
    end)

    # 50 000 lines of about 250 bytes, about 12 MiB, past the 10 MiB at which the kubelet rotates
    # the file.
    flood = marker()
    padding = String.duplicate("x", 200)
    count = 50_000

    writer!(
      env_namespace,
      ~s[for i in $(seq 1 #{count}); do echo "#{flood} $i #{padding}"; done],
      operator_labels("telemetry-flood"),
      dir
    )

    during = marker()
    writer!(namespace(), ~s[sleep 2; echo "#{during}"], %{}, dir)

    await("the flood did not reach the applications' store whole", 300, fn ->
      count(@store, @applications, flood) == count
    end)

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

  # The applications' store, at a limit of 1 MiB, holds days 3, 4 and 5 back, day 4 with more than
  # the limit, and today's lines; EHOS's store holds a line of day 4. Once the applications' store
  # has checked its limit, its days older than its last two are gone, and EHOS's day 4 is still
  # there. With one store for both, as before D-233, EHOS's line would be dropped with the
  # applications' day.
  @tag evidence: "D-233"
  test "the applications' store drops its oldest days past its limit, and EHOS's store keeps its own" do
    revision = Ehos.ClusterRelease.revision()
    on_exit(fn -> {_output, 0} = Ehos.ClusterRelease.rollback(revision, wait: :workloads) end)

    :ok =
      Ehos.ClusterRelease.upgrade(["--set", "telemetry.store.maxSize=1Mi"], wait: :workloads)

    kubectl!(["-n", namespace(), "rollout", "status", "deployment/#{@store}", "--timeout=2m"])

    old = marker()
    insert!(@platform_store, @platform, [line(old, 4)])

    for days <- [3, 5], do: insert!(@store, @applications, [line("#{old} day #{days}", days)])
    # About 4 MiB of base64, which compresses to about 3 MiB: past the limit on its own.
    insert!(@store, @applications, for(_n <- 1..1_000, do: line("#{old} filler", 4, 3_000)))
    flush!(@store)

    await("the applications' store kept its days older than its last two", 120, fn ->
      count(@store, @applications, "#{old} day 5") == 0
    end)

    assert count(@store, @applications, "#{old} filler") == 0
    assert count(@platform_store, @platform, old) == 1
  end

  # A line of `text`, `days_back` days old, with `random` random bytes in base64 after it, so that
  # it does not compress.
  defp line(text, days_back, random \\ 0) do
    time = DateTime.utc_now() |> DateTime.add(-days_back, :day) |> DateTime.to_iso8601()
    filler = if random > 0, do: " " <> Base.encode64(:crypto.strong_rand_bytes(random)), else: ""
    Jason.encode!(%{"_msg" => text <> filler, "_time" => time})
  end

  # `lines` written to `tenant` of `store` itself: the store checks no password of its own, and a
  # port forward passes its network rule (D-232).
  defp insert!(store, tenant, lines) do
    with_store(store, fn port ->
      assert %Req.Response{status: 200} =
               Req.post!("http://127.0.0.1:#{port}/insert/jsonline",
                 body: Enum.map_join(lines, "", &(&1 <> "\n")),
                 headers: [
                   {"content-type", "application/stream+json"},
                   {"accountid", tenant},
                   {"projectid", "0"}
                 ],
                 retry: false
               )
    end)
  end

  # The store's lines written to its files, which its limit counts, with the key only it holds.
  defp flush!(store) do
    with_store(store, fn port ->
      assert %Req.Response{status: 200} =
               Req.post!("http://127.0.0.1:#{port}/internal/force_flush",
                 params: [authKey: admin_key()],
                 retry: false
               )
    end)
  end

  # How many lines holding `text` as a phrase `store` keeps in `tenant`, over the last 30 days.
  defp count(store, tenant, text) do
    with_store(store, fn port ->
      %Req.Response{status: 200, body: body} =
        Req.get!("http://127.0.0.1:#{port}/select/logsql/query",
          params: [query: ~s[_time:30d "#{text}" | stats count() hits]],
          headers: [{"accountid", tenant}, {"projectid", "0"}],
          decode_body: false,
          retry: false
        )

      case String.split(body, "\n", trim: true) do
        [json] -> json |> Jason.decode!() |> Map.fetch!("hits") |> String.to_integer()
        [] -> 0
      end
    end)
  end

  defp with_store(store, fun), do: with_port_forward(namespace(), "service/#{store}", 9428, fun)

  defp admin_key do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "secret",
      @store,
      "-o",
      "jsonpath={.data.admin-key}"
    ])
    |> last_line()
    |> Base.decode64!()
  end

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

    await("the writer could not be created in #{ns}", 20, fn ->
      match?({_output, 0}, kubectl(as ++ ["-n", ns, "create", "-f", path]))
    end)

    on_exit(fn -> kubectl(["-n", ns, "delete", "pod", pod, "--wait=false"]) end)
    pod
  end
end
