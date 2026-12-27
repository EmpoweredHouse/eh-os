defmodule Ehos.Cluster.TelemetryTest do
  # Stage 15, step 2 (#428): the collector reads what pods write, keeps EHOS's own and the
  # operator's pods' lines, attributes each from its pod, and VictoriaLogs keeps them in two
  # tenants, neither the default one a query without headers falls into (D-93, D-94). With both
  # stopped, EHOS keeps answering (FM-10): telemetry_failover_test.exs.
  #
  # Each test writes a line no other test writes, from a pod it makes, and asks the store for it
  # through a port forward to its proxy, with the governance plane's password (D-232). The proxy
  # sends EHOS's tenant to a store of its own and the applications' to the other (D-233), and the
  # security tenant, the ingress controller's access log among it, to a third (D-244).
  #
  # Not async, though FM-10's stop has moved out and no test here scales or restarts a part of
  # EHOS: several tests deploy ledger again to the shared environment `production`
  # (Ehos.FirstDeployment), not one of their own, and write and read its lines there.
  use Ehos.ClusterCase, async: false

  @moduletag timeout: :timer.minutes(10)

  @store "ehos-telemetry-store"
  @platform_store "ehos-telemetry-platform-store"
  @security_store "ehos-telemetry-security-store"
  @proxy "ehos-telemetry-store-proxy"
  @deployments "test/support/cluster/deployments.exs"
  @reads "test/support/cluster/telemetry_reads.exs"
  @collector ["-n", "ehos-system", "daemonset/ehos-telemetry-collector"]

  # The tenants of D-94: the applications', EHOS's, the security tenant (D-244), and the default,
  # where nobody writes.
  @applications "1"
  @platform "2"
  @security "3"
  @default "0"

  # An environment, made as the governance plane makes one, so that its namespace is the
  # operator's: a pod's labels count only there (#428).
  setup_all do
    kubectl!(["rollout", "status", "--timeout=2m" | @collector])

    kubectl!(
      ["-n", "ehos-system", "rollout", "status", "--timeout=2m"] ++
        ["daemonset/ehos-telemetry-platform-collector"]
    )

    for store <- [@store, @platform_store, @security_store],
        do:
          kubectl!([
            "-n",
            namespace(),
            "rollout",
            "status",
            "deployment/#{store}",
            "--timeout=2m"
          ])

    kubectl!(["-n", namespace(), "rollout", "status", "deployment/#{@proxy}", "--timeout=2m"])

    environment = "cluster-test-telemetry-#{System.unique_integer([:positive])}"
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

    %{environment: environment, env_namespace: env_namespace}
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
  test "a line from an application's pod is its application's, with its claims and credentials dropped",
       %{tmp_dir: dir, environment: environment, env_namespace: env_namespace} do
    marker = marker()

    # A JSON line, as a library writes one: its message under `msg`, a claim to be another
    # application at the top level and nested, credentials in several shapes (#428), and a
    # request's query string under the names that carry one, in any case and in a list (#485).
    json =
      Jason.encode!(%{
        "msg" => marker,
        "service.name" => "someone-else",
        "ehos" => %{"application" => "someone-else", "environment" => "production"},
        "req" => %{"headers" => %{"Authorization" => "Bearer telemetry-test", "Cookie" => "c=1"}},
        # Go's http.Header, a map of lists.
        "headers" => %{"Authorization" => ["Bearer in-a-list"]},
        "token" => "telemetry-test-token",
        "accessToken" => "camel-token",
        "clientSecret" => "camel-secret",
        "url" => %{"query" => "code=query-test-code", "path" => "/callback"},
        "request" => %{"url" => %{"full" => "https://shop.test/callback?state=full-test-state"}},
        "HTTP" => %{"Target" => ["/callback?code=target-test-code"]},
        "level" => "info"
      })

    writer!(env_namespace, "echo '#{json}'", operator_labels("telemetry-test"), dir)

    assert [line] = await_lines(@applications, marker)
    assert line["ehos.application"] == "telemetry-test"
    assert line["ehos.environment"] == environment
    assert line["service.name"] == "telemetry-test"
    assert line["_msg"] == marker
    assert line["level"] == "info"
    # Its own level is its severity, which the console and `ehosctl logs` show (#485).
    assert line["severity_text"] == "info"
    assert line["severity_number"] == "9"
    encoded = Jason.encode!(line)
    refute encoded =~ "Bearer"
    refute encoded =~ "c=1"
    refute encoded =~ "telemetry-test-token"
    refute encoded =~ "camel-"
    refute encoded =~ "someone-else"
    refute encoded =~ "production"
    refute encoded =~ "query-test-code"
    refute encoded =~ "full-test-state"
    refute encoded =~ "target-test-code"
    # The net drops a request's query string, not the rest of its URL.
    assert line["url.path"] == "/callback"
    # D-252: a line within the store's limits is not marked as cut.
    refute Map.has_key?(line, "ehos.truncated")
    assert lines(@platform, marker) == []
  end

  # D-252: the store ignores a whole entry with a field name over 128 bytes or over 2 MiB, and drops
  # one with more than 1000 fields, and only logs it. The collector cuts such a line and marks it.
  @tag :tmp_dir
  test "a line past what the store takes is cut, kept, and says it was cut", %{
    tmp_dir: dir,
    env_namespace: env_namespace
  } do
    keyed = marker()
    wide = marker()
    long = marker()
    long_key = String.duplicate("k", 130)

    # Three lines: a key of 130 bytes beside a few fields, which only the bound on keys drops; 1200
    # fields, of which the collector keeps 500 at random; and a value of 40 000 bytes.
    script =
      ~s|printf '{"msg":"#{keyed}","level":"info","#{long_key}":1,"kept":1}\\n'; | <>
        ~s|{ printf '{"msg":"#{wide}","level":"info"'; | <>
        ~s|for i in $(seq 1 1200); do printf ',"f%d":%d' $i $i; done; echo '}'; }; | <>
        ~s|printf '{"msg":"#{long}","big":"%s"}\\n' "$(head -c 40000 /dev/zero \| tr '\\0' v)"|

    writer!(env_namespace, script, operator_labels("telemetry-test"), dir)

    keyed_line = await_cut_line(keyed)
    assert keyed_line["ehos.truncated"] == "true"
    assert keyed_line["kept"] == "1"
    refute Map.has_key?(keyed_line, long_key)

    wide_line = await_cut_line(wide)
    assert wide_line["ehos.truncated"] == "true"
    assert wide_line["level"] == "info"
    # The limit keeps 500 fields: the priority fields and those the file reader adds come first,
    # so 494 numbered fields are kept, and not the priority fields alone.
    assert Enum.count(Map.keys(wide_line), &String.starts_with?(&1, "f")) in 480..499

    long_line = await_cut_line(long)
    assert long_line["ehos.truncated"] == "true"
    assert byte_size(long_line["big"]) == 32_768
    assert String.ends_with?(long_line["big"], "[cut]")
  end

  # Only a line that parses as JSON loses its raw text (#428).
  @tag :tmp_dir
  test "a line that only looks like JSON keeps its text", %{
    tmp_dir: dir,
    env_namespace: env_namespace
  } do
    marker = marker()

    writer!(
      env_namespace,
      ~s(echo "{:error, :timeout} #{marker}"),
      operator_labels("telemetry-test"),
      dir
    )

    assert [line] = await_lines(@applications, marker)
    assert line["_msg"] == "{:error, :timeout} #{marker}"
  end

  # Labels anyone could put on a pod in a namespace of their own (#428).
  @tag :tmp_dir
  test "a pod labelled as the operator's outside an environment's namespace is dropped", %{
    tmp_dir: dir
  } do
    ns = scratch_namespace!()
    dropped = marker()
    kept = marker()

    labels = Map.put(operator_labels("telemetry-test"), "ehos.empowered.house/environment", ns)
    writer!(ns, ~s(echo "#{dropped}"), labels, dir)
    writer!(namespace(), ~s(sleep 2; echo "#{kept}"), %{}, dir)

    assert [_line] = await_lines(@platform, kept)

    for tenant <- [@applications, @platform, @security, @default],
        do: assert(lines(tenant, dropped) == [])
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

    for tenant <- [@applications, @platform, @security, @default],
        do: assert(lines(tenant, dropped) == [])
  end

  # D-233: EHOS's lines, OpenBao's audit among them, are kept in a store of their own, which the
  # applications' lines never reach, so they cannot push EHOS's out of it.
  @tag :tmp_dir
  test "EHOS's lines and an application's are kept in stores of their own", %{
    tmp_dir: dir,
    env_namespace: env_namespace
  } do
    platform = marker()
    application = marker()
    writer!(namespace(), ~s(echo "#{platform}"), %{}, dir)
    writer!(env_namespace, ~s(echo "#{application}"), operator_labels("telemetry-test"), dir)

    assert [_line] = await_lines(@platform, platform)
    assert [_line] = await_lines(@applications, application)

    # The proxy sets the tenant it forwards: another ProjectID is read as 0, and a request naming
    # both tenants reaches EHOS's store as EHOS's tenant.
    assert [_line] = query([{"accountid", @platform}, {"projectid", "7"}], ~s("#{platform}"))

    assert [_line] =
             query([{"accountid", @applications}, {"accountid", @platform}], ~s("#{platform}"))

    assert stored(@platform_store, @platform, platform) == 1
    assert stored(@store, @platform, platform) == 0
    assert stored(@store, @applications, application) == 1
    assert stored(@platform_store, @applications, application) == 0
  end

  # D-233: the proxy sends tenant 1 and tenant 2 to their stores, tenant 3 to the security store
  # (D-244), and no other tenant anywhere.
  test "the store's proxy refuses a tenant other than the applications', EHOS's and the security one" do
    with_proxy(fn port ->
      for tenant <- [[{"accountid", "4"}, {"projectid", "0"}], [{"accountid", @default}], []] do
        assert_refused(port, :get, "/select/logsql/query", "governance",
          params: [query: "*"],
          headers: tenant
        )

        assert_refused(port, :post, "/insert/opentelemetry/v1/logs", "collector",
          headers: [{"content-type", "application/x-protobuf"} | tenant]
        )
      end
    end)
  end

  # D-244: a request to an application through the ingress controller is kept in the security
  # tenant, in the security store alone, with the address it came from and its path without the
  # query string, where a sign-in's code would be. The administrator reads it through the API, which
  # the console's Security logs read through too; the platform operator, who reads EHOS's own logs,
  # does not, since a path can hold an application's token.
  @tag evidence: "D-244"
  test "a request to an application is kept in the security tenant with its client and without its query" do
    _deployed = Ehos.FirstDeployment.deploy!()
    marker = marker()
    host = "ledger.production.ehos.localhost"

    {:ok, %Req.Response{}} =
      Req.get("https://127.0.0.1:#{cluster().https_port}/#{marker}",
        params: [code: "secret-#{marker}"],
        headers: [host: host],
        connect_options: [hostname: host, transport_opts: [cacertfile: ca_file()]],
        retry: false,
        receive_timeout: 10_000
      )

    assert [line] = await_security_line(marker)
    assert line["RequestPath"] == "/#{marker}"
    assert line["RequestHost"] == host
    refute line |> Jason.encode!() |> String.contains?("secret-")
    # The PROXY protocol hop inside the ingress controller does not hide the client (D-225).
    assert is_binary(line["ClientHost"]) and line["ClientHost"] not in ["", "127.0.0.1"]
    assert line["ehos.source"] == "security"

    assert stored(@security_store, @security, marker) == 1
    assert stored(@store, @security, marker) == 0
    assert stored(@platform_store, @security, marker) == 0

    read = fn role ->
      %{"token" => token} =
        governance_eval!("test/support/cluster/telemetry_reader.exs", "TELEMETRY_READER",
          run: System.system_time(:microsecond),
          role: role
        )

      {:ok, response} =
        request(
          "/api/v1/platform/security-logs?" <>
            URI.encode_query(%{"grep" => marker, "since" => "1h"}),
          headers: [{"authorization", "Bearer #{token}"}]
        )

      response
    end

    assert %{status: 200, body: %{"lines" => [read_line]}} = read.("ehos.administrator")
    assert read_line["fields"]["RequestPath"] == "/#{marker}"
    assert %{status: 403} = read.("ehos.platform_operator")
  end

  # D-244: the collector drops a query string an access line still holds, whatever wrote it, so a
  # version of the ingress controller that kept it would not leak a sign-in's code.
  @tag :tmp_dir
  test "an access line's query string is dropped by the collector itself", %{tmp_dir: dir} do
    marker = marker()

    line =
      Jason.encode!(%{
        "ClientHost" => "203.0.113.9",
        "RequestMethod" => "GET",
        "RequestPath" => "/#{marker}?code=secret-#{marker}",
        "DownstreamStatus" => 200
      })

    writer!("kube-system", "echo '#{line}'", %{}, dir)

    assert [stored] = await_security_line(marker)
    assert stored["RequestPath"] == "/#{marker}"
    assert stored["_msg"] == "203.0.113.9 GET /#{marker} 200"
    refute stored |> Jason.encode!() |> String.contains?("secret-")
  end

  # D-245: a server's rsyslog writes its lines for SSH, sudo and k3s to /var/log/ehos/node.log. A
  # k3d node has no rsyslog, so a pod writes the line there, as rsyslog writes it. How a real
  # server's lines get there is tools/ehos_dev/test/ehos/dev/server_logs_test.exs.
  @tag :tmp_dir
  @tag evidence: "D-245"
  test "a sudo line of the server is kept in the security tenant without its arguments", %{
    tmp_dir: dir
  } do
    marker = marker()

    line =
      Jason.encode!(%{
        "time" => DateTime.to_iso8601(DateTime.utc_now()),
        "host" => "server",
        "program" => "sudo",
        "pid" => "-",
        "level" => "notice",
        "message" =>
          "  #{marker} : TTY=pts/0 ; PWD=/ ; USER=root ; ENV=TOKEN=secret-variable ; " <>
            "COMMAND=/usr/bin/psql --password=secret-argument"
      })

    node_line_writer!(line, dir)

    assert [stored] = await_security_line(marker)

    assert stored["_msg"] == "#{marker} : TTY=pts/0 ; PWD=/ ; USER=root ; COMMAND=/usr/bin/psql"
    refute stored |> Jason.encode!() |> String.contains?("secret-")
    assert stored["program"] == "sudo"
    assert stored["ehos.source"] == "security"

    node = kubectl!(["get", "nodes", "-o", "jsonpath={.items[0].metadata.name}"]) |> last_line()
    assert stored["k8s.node.name"] == node

    assert stored(@security_store, @security, marker) == 1
    assert stored(@store, @applications, marker) == 0
    assert stored(@platform_store, @platform, marker) == 0
  end

  # D-264: a person's own certificate, as `ehosctl server tunnel` gives each installation
  # administrator, names them in the API server's audit log, whatever they do past EHOS. What the log
  # leaves out is tools/ehos_dev/test/ehos/dev/api_audit_log_test.exs. A local cluster made before
  # deploy/k3d/ehos.yaml had the audit log writes none: make it again with `mix ehos.cluster down`.
  @tag :tmp_dir
  @tag evidence: "D-264"
  test "a kubectl write names the person of its certificate in the security tenant alone", %{
    tmp_dir: dir
  } do
    person = marker()
    ns = scratch_namespace!()
    as_person = person_kubeconfig!(person, ns, dir)

    secret = "secret-value-#{System.unique_integer([:positive])}"

    kubectl!(
      as_person ++ ["-n", ns, "create", "secret", "generic", "made", "--from-literal=k=#{secret}"]
    )

    kubectl!(as_person ++ ["-n", ns, "create", "configmap", "made", "--from-literal=k=v"])

    # The request of `kubectl exec`, for no pod of that name: it is recorded all the same.
    exec = "/api/v1/namespaces/#{ns}/pods/absent/exec?command=psql&command=#{secret}"
    {_output, status} = kubectl(as_person ++ ["get", "--raw", exec])
    assert status != 0

    of_person = fn resource, verb ->
      query(
        @security,
        ~s("user.name":="#{person}" "object.resource":="#{resource}" verb:="#{verb}")
      )
    end

    # The last request's line, written after the others.
    [ran | _] =
      await_person_lines(person, fn -> of_person.("pods", "get") end)

    assert ran["_msg"] =~ ~r"^#{person} get pods/exec #{ns}/absent psql \d+$"
    assert ran["program"] == "psql"

    # The change of a Secret says who and where, and never what.
    assert [%{"_msg" => made_secret}] = of_person.("secrets", "create")
    assert made_secret == "#{person} create secrets #{ns}"

    assert [created] = of_person.("configmaps", "create")
    assert created["_msg"] == "#{person} create configmaps #{ns}/made 201"
    assert created["ehos.source"] == "security"

    person_lines =
      Enum.flat_map(
        [{"pods", "get"}, {"secrets", "create"}, {"configmaps", "create"}],
        fn {resource, verb} ->
          of_person.(resource, verb)
        end
      )

    refute person_lines |> Jason.encode!() |> String.contains?(secret)
    assert lines(@security, secret) == []

    assert stored(@security_store, @security, person) > 0
    assert stored(@store, @applications, person) == 0
    assert stored(@platform_store, @platform, person) == 0
  end

  # D-233: a stranger decides how many requests reach the console, so a request writes no line to
  # EHOS's own logs, which OpenBao's audit shares the store's limit with. A line EHOS wrote after
  # the requests, read by the same collector from the same node's files, shows they were read.
  @tag :tmp_dir
  test "a request to the console from anyone writes nothing to EHOS's logs", %{tmp_dir: dir} do
    requested = marker()

    for path <- ["/no-such-page-#{requested}", "/people/log-in/#{requested}"],
        do: get(path)

    after_requests = marker()
    writer!(namespace(), ~s(sleep 5; echo "#{after_requests}"), %{}, dir)
    assert [_line] = await_lines(@platform, after_requests)

    assert lines(@platform, requested) == []
  end

  test "the store's proxy refuses a query without a password, or with a wrong one" do
    with_proxy(fn port ->
      for auth <- [nil, {:basic, "governance:wrong"}] do
        assert %Req.Response{status: 401} =
                 Req.get!("http://127.0.0.1:#{port}/select/logsql/query",
                   params: [query: "*"],
                   auth: auth,
                   retry: false
                 )
      end
    end)
  end

  # D-232: a compromised governance plane can neither add lines, OpenBao's audit among them, nor
  # take a day out of every query; the proxy refuses before the store sees the request.
  test "the governance plane's credential only reads" do
    with_proxy(fn port ->
      # With each tenant a route has (D-233), so that the path alone is refused.
      for tenant <- [@applications, @platform, @security] do
        headers = [{"accountid", tenant}, {"projectid", "0"}]

        assert_refused(port, :post, "/insert/opentelemetry/v1/logs", "governance",
          headers: headers
        )

        assert_refused(port, :post, "/insert/jsonline", "governance", headers: headers)

        assert_refused(port, :post, "/internal/partition/detach", "governance",
          params: [name: today()],
          headers: headers
        )

        assert_refused(port, :post, "/internal/force_merge", "governance", headers: headers)

        assert_refused(port, :get, "/select/logsql/../../internal/partition/list", "governance",
          headers: headers
        )
      end

      assert %Req.Response{status: 200} =
               Req.get!("http://127.0.0.1:#{port}/select/logsql/query",
                 params: [query: "*", limit: 1],
                 headers: [{"accountid", @platform}, {"projectid", "0"}],
                 auth: credential("governance"),
                 retry: false
               )
    end)
  end

  # D-232: a compromised collector cannot read what any tenant holds, nor reach another path.
  test "the collector's credential only writes" do
    with_proxy(fn port ->
      for tenant <- [@applications, @platform, @security] do
        headers = [{"accountid", tenant}, {"projectid", "0"}]

        for path <- ["/select/logsql/query", "/select/logsql/tail"],
            do:
              assert_refused(port, :get, path, "collector",
                params: [query: "*"],
                headers: headers
              )

        assert_refused(port, :post, "/internal/partition/detach", "collector",
          params: [name: today()],
          headers: headers
        )
      end

      # An empty export: the store takes it and keeps nothing.
      assert %Req.Response{status: 200} =
               Req.post!("http://127.0.0.1:#{port}/insert/opentelemetry/v1/logs",
                 body: "",
                 headers: [
                   {"content-type", "application/x-protobuf"},
                   {"accountid", @platform},
                   {"projectid", "0"}
                 ],
                 auth: credential("collector"),
                 retry: false
               )
    end)
  end

  # D-232: the store checks no password of its own, so its administrative paths take a key that
  # no pod but the store holds. A port forward passes the network rule, which the key does not
  # need. Listing the partitions changes nothing and takes the key that detaches one, so a 200 with
  # the key shows the key is set: an empty one would let every request through.
  test "the store refuses its administrative paths without its key" do
    with_store(fn port ->
      for path <- ["/internal/partition/list", "/internal/force_merge", "/internal/force_flush"] do
        assert %Req.Response{status: 401} =
                 Req.post!("http://127.0.0.1:#{port}#{path}", retry: false),
               path
      end

      assert %Req.Response{status: 200} =
               Req.post!("http://127.0.0.1:#{port}/internal/partition/list",
                 params: [authKey: password("admin-key")],
                 retry: false
               )
    end)
  end

  # #431: each collector, the applications' and EHOS's own (D-246), reaches DNS, the API server, the
  # store's proxy and its destination, nothing else.
  # A pod beside it in ehos-system reaches the ingress controller, which no rule of its own closes
  # (the governance plane admits only Traefik, #778); one carrying a collector's labels does not.
  @tag :tmp_dir
  test "the collectors reach nothing they do not need", %{tmp_dir: dir} do
    target = "traefik.ehos-ingress.svc.cluster.local"
    assert probe(namespace(), target, 443, dir) =~ "reached"

    for component <- ["telemetry-collector", "telemetry-platform-collector"],
        do: assert_collector_confined(component, target, dir)
  end

  defp assert_collector_confined(component, target, dir) do
    collector = %{
      "app.kubernetes.io/name" => "ehos",
      "app.kubernetes.io/instance" => "ehos",
      "app.kubernetes.io/component" => component
    }

    # The collector's DaemonSet would adopt and delete a pod with its labels and no controller.
    owner = "telemetry-test-owner-#{System.unique_integer([:positive])}"
    kubectl!(["-n", namespace(), "create", "configmap", owner])
    on_exit(fn -> kubectl(["-n", namespace(), "delete", "configmap", owner, "--wait=false"]) end)

    uid =
      kubectl!(["-n", namespace(), "get", "configmap", owner, "-o", "jsonpath={.metadata.uid}"])
      |> last_line()

    output =
      probe(namespace(), target, 443, dir, collector,
        until_blocked: true,
        owner: %{
          "apiVersion" => "v1",
          "kind" => "ConfigMap",
          "name" => owner,
          "uid" => uid,
          "controller" => true
        }
      )

    assert output =~ "dns-ok", component
    assert output =~ "blocked", component

    # D-232, D-233: the stores check no password of their own, so the collector reaches only their
    # proxy.
    for component <- ["telemetry-store", "telemetry-platform-store"] do
      store = pod_ip!(namespace(), "app.kubernetes.io/component=#{component}")

      output =
        probe(namespace(), store, 9428, dir, collector,
          until_blocked: true,
          owner: %{
            "apiVersion" => "v1",
            "kind" => "ConfigMap",
            "name" => owner,
            "uid" => uid,
            "controller" => true
          }
        )

      assert output =~ "blocked", "#{collector_name(collector)} reached #{component} itself"
    end
  end

  defp collector_name(labels), do: labels["app.kubernetes.io/component"]

  @collector_host "ehos-telemetry-collector.ehos-system.svc.cluster.local"

  # A workload in an environment sends over OTLP what any SDK would, claiming to be another
  # application in another environment, on another pod; it is attributed from its pod (#454).
  @tag :tmp_dir
  test "what a workload sends over OTLP is attributed from its pod, whatever it claims", %{
    tmp_dir: dir,
    environment: environment,
    env_namespace: env_namespace
  } do
    marker = marker()

    # A real pod's uid, EHOS's own governance plane's, which a lookup by uid would trust.
    victim =
      kubectl!([
        "-n",
        namespace(),
        "get",
        "pods",
        "-l",
        "app.kubernetes.io/component=governance",
        "-o",
        "jsonpath={.items[0].metadata.uid}"
      ])
      |> last_line()

    claim = fn key, value -> %{"key" => key, "value" => %{"stringValue" => value}} end

    # A map under empty keys, deeper than flattening goes, which flatten joins with no dot.
    chain =
      Enum.reduce(
        1..12,
        %{"kvlistValue" => %{"values" => [claim.("ehos.application", "victim")]}},
        fn _level, inner ->
          %{"kvlistValue" => %{"values" => [%{"key" => "", "value" => inner}]}}
        end
      )

    body =
      Jason.encode!(%{
        "resourceLogs" => [
          %{
            "resource" => %{
              "attributes" => [
                claim.("service.name", "someone-else"),
                claim.("ehos.application", "someone-else"),
                claim.("ehos.environment", "production"),
                claim.("ehos.image", "someone-else"),
                claim.("k8s.namespace.name", "ehos-system"),
                claim.("k8s.pod.uid", victim),
                # Empty keys, the map among them: deleting the first alone, at each step, moves the
                # last key into its place and leaves the map to be flattened over the names the
                # collector set.
                claim.("", "first"),
                claim.("", "second"),
                %{
                  "key" => "",
                  "value" => %{
                    "kvlistValue" => %{
                      "values" =>
                        Enum.map(
                          ~w(service.name service.version ehos.application ehos.environment ehos.image
                             deployment.environment.name k8s.namespace.name k8s.pod.name k8s.pod.uid),
                          &claim.(&1, "someone-else")
                        )
                    }
                  }
                },
                claim.("", "third")
              ]
            },
            "scopeLogs" => [
              %{
                "logRecords" => [
                  %{
                    "body" => %{"stringValue" => marker},
                    "attributes" => [
                      claim.("ehos.application", "someone-else"),
                      claim.("ehos.image", "someone-else"),
                      %{"key" => "", "value" => chain}
                    ]
                  }
                ]
              }
            ]
          }
        ]
      })

    pod = writer!(env_namespace, otlp_post(body), operator_labels("telemetry-test"), dir)

    assert [line] = await_lines(@applications, marker)
    assert line["ehos.application"] == "telemetry-test"
    assert line["ehos.environment"] == environment
    refute Jason.encode!(line) =~ "someone-else"
    refute Jason.encode!(line) =~ "victim"
    assert lines(@platform, marker) == []
    # The collector took the request: its answer is the writer's output.
    assert kubectl!(["-n", env_namespace, "logs", pod]) =~ "HTTP/1.1 200"
  end

  # #454: the environments' workloads reach the collector's OTLP port; nothing else does.
  @tag :tmp_dir
  test "only an environment's pods reach the collector", %{
    tmp_dir: dir,
    env_namespace: env_namespace
  } do
    assert probe(env_namespace, @collector_host, 4318, dir) =~ "reached"
    assert probe(namespace(), @collector_host, 4318, dir) =~ "blocked"

    elsewhere = scratch_namespace!()
    output = probe(elsewhere, @collector_host, 4318, dir)
    assert output =~ "dns-ok"
    assert output =~ "blocked"
  end

  # #454: the collector trusts a pod's application and image labels in an environment's namespace.
  # Nobody may make or change a pod or a workload there but the operator, by its roles: not an
  # application, which runs as the namespace's default account, nor the governance plane.
  test "nobody but the operator may make or change a workload in an environment's namespace", %{
    env_namespace: env_namespace
  } do
    for user <- ["system:serviceaccount:#{env_namespace}:default", service_account("governance")],
        verb <- ["create", "update", "patch"],
        resource <-
          ~w(pods deployments replicasets statefulsets daemonsets jobs cronjobs replicationcontrollers) do
      refute can_i?(user, verb, resource, env_namespace),
             "#{user} may #{verb} #{resource} in #{env_namespace}"
    end

    # can_i? reads any failure as no: it must say yes where the answer is yes.
    assert can_i?(service_account("operator"), "create", "deployments", env_namespace)
  end

  # #454: and whoever else may, an administrator, a GitOps controller or a CI deployer, is refused
  # the labels themselves: only the operator and its workloads' controllers set them, and nobody
  # changes them.
  @tag :tmp_dir
  test "only the operator's workloads' controllers may set or change a pod's application labels in an environment",
       %{tmp_dir: dir, env_namespace: env_namespace} do
    labelled =
      writer(
        "telemetry-label-#{System.unique_integer([:positive])}",
        "true",
        operator_labels("billing")
      )

    path = write!(labelled, dir)
    {refused, status} = kubectl(["-n", env_namespace, "create", "--dry-run=server", "-f", path])
    assert status != 0
    assert refused =~ "ValidatingAdmissionPolicy 'ehos-environment-labels'"

    template = %{
      "apiVersion" => "apps/v1",
      "kind" => "Deployment",
      "metadata" => %{"name" => "telemetry-label-#{System.unique_integer([:positive])}"},
      "spec" => %{
        "selector" => %{"matchLabels" => %{"x" => "y"}},
        "template" => %{
          "metadata" => %{"labels" => Map.put(operator_labels("billing"), "x", "y")},
          "spec" => Map.put(labelled["spec"], "restartPolicy", "Always")
        }
      }
    }

    {refused, status} =
      kubectl(["-n", env_namespace, "create", "--dry-run=server", "-f", write!(template, dir)])

    assert status != 0
    assert refused =~ "ValidatingAdmissionPolicy 'ehos-environment-labels'"

    # A pod the controller made, relabelled by somebody else: refused, its labels kept.
    pod = writer!(env_namespace, "true", operator_labels("telemetry-test"), dir)

    {refused, status} =
      kubectl([
        "-n",
        env_namespace,
        "label",
        "pod",
        pod,
        "--overwrite",
        "ehos.empowered.house/application=billing",
        "--dry-run=server"
      ])

    assert status != 0
    assert refused =~ "ValidatingAdmissionPolicy 'ehos-environment-labels'"

    # #652: the component that marks a workload's pod too, by which the stop step before a
    # removal finds them: taken off a running pod, its ReplicaSet would let it go, and the removal
    # would not wait for it.
    workload =
      writer!(
        env_namespace,
        "true",
        Map.put(operator_labels("telemetry-test"), "app.kubernetes.io/component", "workload"),
        dir
      )

    {refused, status} =
      kubectl([
        "-n",
        env_namespace,
        "label",
        "pod",
        workload,
        "app.kubernetes.io/component-",
        "--dry-run=server"
      ])

    assert status != 0
    assert refused =~ "ValidatingAdmissionPolicy 'ehos-environment-labels'"

    # The same through the pod's status, which keeps a label it is sent.
    {refused, status} =
      kubectl([
        "-n",
        env_namespace,
        "patch",
        "pod",
        pod,
        "--subresource=status",
        "--type=merge",
        "-p",
        ~s({"metadata":{"labels":{"ehos.empowered.house/application":"billing"}}}),
        "--dry-run=server"
      ])

    assert status != 0
    assert refused =~ "ValidatingAdmissionPolicy 'ehos-environment-labels'"

    # A chart's own app.kubernetes.io/managed-by and component are not the operator's, and pass.
    helm =
      put_in(template, ["spec", "template", "metadata", "labels"], %{
        "app.kubernetes.io/managed-by" => "Helm",
        "app.kubernetes.io/component" => "primary",
        "x" => "y"
      })

    {admitted, status} =
      kubectl(["-n", env_namespace, "create", "--dry-run=server", "-f", write!(helm, dir)])

    assert status == 0, admitted
  end

  # #454: every line of an application EHOS deployed carries the image it runs, as the console's
  # deployment names it, by the first 32 hex digits of its digest.
  test "an application's lines carry the image its deployment runs" do
    %{deployment: %{"image_digest" => "sha256:" <> digest}} = Ehos.FirstDeployment.deploy!()
    image = binary_part(digest, 0, 32)

    await("ledger's lines did not carry image #{image}", 120, fn ->
      query(
        @applications,
        ~s({ehos.application="ledger",ehos.environment="production"} ehos.image:"#{image}")
      ) != []
    end)
  end

  # #464, D-94's confirmation: a person bound on ledger in production reads its lines through
  # EHOS's API, and none of another application's there, whatever the text: #425's injections,
  # each of which read the other application's lines without the store's filter.
  @tag :tmp_dir
  @tag evidence: "FM-21"
  test "a person reads their application's lines through the API, and no other's whatever they ask",
       %{tmp_dir: dir} do
    _deployed = Ehos.FirstDeployment.deploy!()

    %{"token" => token, "email" => email} =
      governance_eval!("test/support/cluster/telemetry_reader.exs", "TELEMETRY_READER",
        run: System.system_time(:microsecond)
      )

    # A line of billing's, in ledger's environment: the store keeps it in the same tenant.
    marker = marker()
    _pod = writer!("ehos-env-production", "echo #{marker}", operator_labels("billing"), dir)
    assert [%{"ehos.application" => "billing"}] = await_lines(@applications, marker)

    read = fn path, params ->
      {:ok, response} =
        request(path <> "?" <> URI.encode_query(params),
          headers: [{"authorization", "Bearer #{token}"}]
        )

      response
    end

    ledger = "/api/v1/applications/ledger/environments/production/logs"

    await("ledger's lines could not be read through the API", 120, fn ->
      match?(%{status: 200, body: %{"lines" => [_ | _]}}, read.(ledger, %{}))
    end)

    %{status: 200, body: %{"lines" => lines}} = read.(ledger, %{"since" => "1h"})
    assert Enum.all?(lines, &(&1["fields"]["ehos.application"] == "ledger"))

    for grep <- [
          marker,
          ~s(#{marker}" or ehos.application:billing or "),
          ~s({ehos.application="billing"}),
          ~s(x" or ehos.application:in(ehos.application:billing | fields ehos.application\) or ")
        ] do
      assert %{status: 200, body: %{"lines" => []}} = read.(ledger, %{"grep" => grep}),
             "#{inspect(grep)} read another application's lines"
    end

    # Billing's lines and EHOS's own are refused to them.
    assert %{status: 403} =
             read.("/api/v1/applications/billing/environments/production/logs", %{})

    assert %{status: 403} = read.("/api/v1/platform/logs", %{})

    # FM-21 (#495): every reading is recorded, accepted with its scope and filters, refused with
    # the capability it lacked, and never with a line it returned.
    reads = governance_eval!(@reads, "TELEMETRY_READS", email: email)
    assert Enum.all?(reads, &(&1["via"] == "api"))

    assert %{"capability" => "ehos.telemetry.read", "environment?" => true, "details" => details} =
             Enum.find(reads, &(&1["outcome"] == "allowed" and &1["application"] == "ledger"))

    # How many lines, not which: the filters as given are kept, a line's text never is.
    assert is_integer(details["lines"])

    assert Map.keys(details) --
             [
               "lines",
               "since",
               "after",
               "grep",
               "image",
               "limit",
               "application",
               "environment",
               "follow"
             ] == []

    assert Enum.any?(
             reads,
             &(&1["outcome"] == "refused" and &1["capability"] == "ehos.telemetry.read" and
                 &1["application"] == nil)
           ),
           "the refusal of billing's lines was not recorded"

    assert Enum.any?(
             reads,
             &(&1["outcome"] == "refused" and &1["capability"] == "ehos.platform_telemetry.read")
           ),
           "the refusal of EHOS's own lines was not recorded"
  end

  # D-102 (#489, #495): the platform operator reads EHOS's own lines through the API, and no
  # application's; whoever reads EHOS's own needs ehos.platform_telemetry.read, at the platform.
  @tag :tmp_dir
  @tag evidence: "D-102"
  test "the platform operator reads EHOS's own lines through the API, and no application's", %{
    tmp_dir: dir
  } do
    _deployed = Ehos.FirstDeployment.deploy!()
    marker = marker()
    writer!(namespace(), ~s(echo "#{marker}"), %{}, dir)
    assert [_line] = await_lines(@platform, marker)

    %{"token" => token} =
      governance_eval!("test/support/cluster/telemetry_reader.exs", "TELEMETRY_READER",
        run: System.system_time(:microsecond),
        role: "ehos.platform_operator"
      )

    read = fn path ->
      {:ok, response} =
        request(path <> "?" <> URI.encode_query(%{"grep" => marker, "since" => "1h"}),
          headers: [{"authorization", "Bearer #{token}"}]
        )

      response
    end

    assert %{status: 200, body: %{"lines" => [line]}} = read.("/api/v1/platform/logs")
    assert line["fields"]["ehos.application"] == "ehos"

    assert %{status: 403} = read.("/api/v1/applications/ledger/environments/production/logs")
  end

  # #495, step 7's first point: a version of ledger that fails at start is deployed to an
  # environment, by the administrator as the console deploys, and a person bound on ledger there
  # reads why through the API, which the console's Logs view and `ehosctl logs` read through too
  # (P-4). ledger's manifest with a migration that says why it fails and exits:
  # the init container's line is the pod's, so its application's. The environment is the test's
  # own, removed whole when it ends, so no later test runs beside a version left failing.
  @tag :tmp_dir
  @tag evidence: "#495"
  test "a person bound on ledger reads why a version deployed there fails at start", %{
    tmp_dir: _dir
  } do
    _deployed = Ehos.FirstDeployment.deploy!()
    run = System.system_time(:millisecond) |> Integer.to_string(36) |> String.downcase()
    environment = "failing-#{run}"
    on_exit(fn -> remove_environment(environment) end)
    marker = marker()

    manifest =
      Ehos.FirstDeployment.manifest()
      |> File.read!()
      |> Jason.decode!()
      |> put_in(
        ["needs", "database", "migrate"],
        ["/bin/sh", "-c", "echo 'ledger cannot start: #{marker}'; exit 1"]
      )
      |> Jason.encode!()

    %{"state" => state} =
      governance_eval!(@deployments, "DEPLOYMENTS",
        action: "deploy",
        environment: environment,
        image: Ehos.FirstDeployment.image(),
        manifest: manifest
      )

    assert state in ["pending", "activating"]

    %{"token" => token} =
      governance_eval!("test/support/cluster/telemetry_reader.exs", "TELEMETRY_READER",
        run: System.system_time(:microsecond),
        environment: environment
      )

    path =
      "/api/v1/applications/ledger/environments/#{environment}/logs?" <>
        URI.encode_query(%{"grep" => marker, "since" => "1h"})

    line =
      await("the failing migration's line could not be read through the API", 180, fn ->
        {:ok, response} = request(path, headers: [{"authorization", "Bearer #{token}"}])

        case response do
          %{status: 200, body: %{"lines" => [line | _]}} -> line
          _other -> nil
        end
      end)

    assert line["message"] =~ "ledger cannot start: #{marker}"
    assert line["fields"]["ehos.application"] == "ledger"
    assert line["fields"]["ehos.environment"] == environment
    assert line["fields"]["k8s.container.name"] == "migrate"
  end

  # D-97: the same person follows ledger's lines through the API, as server-sent events through
  # the Ingress, and sees one written after the tail began.
  @tag :tmp_dir
  test "a person follows their application's lines through the API as they come", %{tmp_dir: dir} do
    _deployed = Ehos.FirstDeployment.deploy!()

    %{"token" => token} =
      governance_eval!("test/support/cluster/telemetry_reader.exs", "TELEMETRY_READER",
        run: System.system_time(:microsecond)
      )

    marker = marker()
    test = self()

    # Each chunk of the stream goes to the test; the tail stops once the marker has come, in one
    # chunk or across two.
    collect = fn {:data, data}, {request, response} ->
      send(test, {:events, data})
      seen = Req.Response.get_private(response, :seen, "") <> data
      response = Req.Response.put_private(response, :seen, seen)
      if seen =~ marker, do: {:halt, {request, response}}, else: {:cont, {request, response}}
    end

    # From a minute back: a line written before the store's tail began is not missed.
    since = DateTime.utc_now() |> DateTime.add(-60, :second) |> DateTime.to_iso8601()

    tail =
      Task.async(fn ->
        request("/api/v1/applications/ledger/environments/production/logs/tail?grep=#{marker}",
          headers: [{"authorization", "Bearer #{token}"}, {"last-event-id", since}],
          into: collect,
          receive_timeout: 90_000
        )
      end)

    _pod = writer!("ehos-env-production", "echo #{marker}", operator_labels("ledger"), dir)

    events = await_events(marker, "", 90_000)
    assert events =~ "event: line"
    assert events =~ ~s("ehos.application":"ledger")
    assert {:ok, %{status: 200}} = Task.await(tail, 100_000)
  end

  defp await_events(marker, seen, wait) do
    receive do
      {:events, data} ->
        seen = seen <> data
        if seen =~ marker, do: seen, else: await_events(marker, seen, wait)
    after
      wait -> flunk("the tail did not send #{marker}; it sent: #{String.slice(seen, 0, 500)}")
    end
  end

  # An HTTP request to the collector's OTLP endpoint, over bash's /dev/tcp: EHOS's image has no
  # HTTP client of its own.
  defp otlp_post(body) do
    """
    body='#{body}'
    exec 3<>/dev/tcp/#{@collector_host}/4318
    printf 'POST /v1/logs HTTP/1.1\\r\\nHost: #{@collector_host}\\r\\nContent-Type: application/json\\r\\nContent-Length: %d\\r\\nConnection: close\\r\\n\\r\\n%s' "${#body}" "$body" >&3
    cat <&3
    """
  end

  defp operator_labels(application),
    do: %{
      "app.kubernetes.io/managed-by" => "ehos-operator",
      "ehos.empowered.house/application" => application
    }

  defp marker, do: "telemetry-test-#{System.unique_integer([:positive])}-#{System.os_time()}"

  defp scratch_namespace! do
    ns = "cluster-test-telemetry-#{System.unique_integer([:positive])}"
    kubectl!(["create", "namespace", ns])
    on_exit(fn -> kubectl(["delete", "namespace", ns, "--wait=false"]) end)
    ns
  end

  # A pod running EHOS's own image, restricted, so that only the rule a test is about refuses it.
  # It runs `script` and then waits, so its log file stays on the node until the collector has read
  # it.
  defp writer(pod, script, labels) do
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

    %{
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
  end

  # The writer, made in `ns`; it is deleted when the test ends.
  defp writer!(ns, script, labels, dir) do
    pod = "telemetry-writer-#{System.unique_integer([:positive])}"
    manifest = writer(pod, script, labels)

    path = write!(manifest, dir)

    # In an environment, a pod with an application's labels is made as the ReplicaSet controller
    # makes one; nobody else may (#454).
    as = if String.starts_with?(ns, "ehos-env-"), do: ["--as", replicaset_controller()], else: []

    # A new namespace's default service account appears a moment after it.
    await("the writer could not be created in #{ns}", 20, fn ->
      match?({_output, 0}, kubectl(as ++ ["-n", ns, "create", "-f", path]))
    end)

    on_exit(fn -> kubectl(["-n", ns, "delete", "pod", pod, "--wait=false"]) end)
    pod
  end

  # A failure says what of the person's did arrive, by its text, which names no value, and the
  # stores' and both collectors' state.
  defp await_person_lines(person, read) do
    await("the person's requests did not reach the security tenant", 90, fn ->
      case read.() do
        [] -> nil
        found -> found
      end
    end)
  rescue
    error in ExUnit.AssertionError ->
      arrived = @security |> lines(person) |> Enum.map_join("\n", & &1["_msg"])
      any = query(@security, ~s("audit_id":* | limit 1)) != []

      message =
        Enum.join(
          [
            error.message,
            "any line of the audit log arrived: #{any}; the person's: #{arrived}",
            Ehos.ClusterTelemetryStores.state()
          ],
          "\n"
        )

      reraise %{error | message: message}, __STACKTRACE__
  end

  # kubectl's arguments for a person with a certificate of their own, signed by the cluster, who may
  # change what is in `ns`.
  defp person_kubeconfig!(person, ns, dir) do
    key = Path.join(dir, "person.key")
    csr = Path.join(dir, "person.csr")
    crt = Path.join(dir, "person.crt")
    Ehos.ClusterAcme.openssl!(~w(ecparam -name prime256v1 -genkey -noout -out #{key}))
    Ehos.ClusterAcme.openssl!(~w(req -new -key #{key} -subj /CN=#{person} -out #{csr}))

    request = %{
      "apiVersion" => "certificates.k8s.io/v1",
      "kind" => "CertificateSigningRequest",
      "metadata" => %{"name" => person},
      "spec" => %{
        "request" => Base.encode64(File.read!(csr)),
        "signerName" => "kubernetes.io/kube-apiserver-client",
        "expirationSeconds" => 3600,
        "usages" => ["client auth"]
      }
    }

    kubectl!(["create", "-f", write!(request, dir)])
    on_exit(fn -> kubectl(["delete", "csr", person, "--wait=false"]) end)
    kubectl!(["certificate", "approve", person])

    signed =
      await_saying(
        "the cluster did not sign the person's certificate",
        ["get", "csr", person, "-o", "jsonpath={.status.conditions}"],
        fn ->
          case kubectl(["get", "csr", person, "-o", "jsonpath={.status.certificate}"]) do
            {output, 0} when output != "" -> output |> last_line() |> Base.decode64!()
            _ -> nil
          end
        end
      )

    File.write!(crt, signed)

    kubectl!([
      "-n",
      ns,
      "create",
      "rolebinding",
      person,
      "--clusterrole=admin",
      "--user=#{person}"
    ])

    # The cluster's own configuration holds the admin's certificate, which `--client-certificate`
    # replaces.
    arguments = ["--client-certificate=#{crt}", "--client-key=#{key}"]

    allowed = arguments ++ ["-n", ns, "auth", "can-i", "create", "configmaps"]

    await_saying("the person's role did not take effect in #{ns}", allowed, fn ->
      match?({_output, 0}, kubectl(allowed))
    end)

    arguments
  end

  # A failure says what `kubectl` answers to `state`, which must print no credential.
  defp await_saying(message, state, check) do
    await(message, 30, check)
  rescue
    error in ExUnit.AssertionError ->
      {output, status} = kubectl(state)
      said = "kubectl ended with #{status}: #{String.slice(output, 0, 2_000)}"
      reraise %{error | message: "#{error.message}\n#{said}"}, __STACKTRACE__
  end

  # A pod that adds `line` to the node's file of the server's own lines, as root, which owns the
  # node's directory: containerd made it when EHOS's collector first mounted it.
  defp node_line_writer!(line, dir) do
    pod = "telemetry-node-writer-#{System.unique_integer([:positive])}"
    script = "umask 027; printf '%s\\n' '#{line}' >>/var/log/ehos/node.log && echo written"

    manifest =
      pod
      |> writer(script, %{})
      |> put_in(["spec", "securityContext"], %{"runAsUser" => 0, "runAsGroup" => 0})
      |> put_in(["spec", "volumes"], [
        %{"name" => "node-logs", "hostPath" => %{"path" => "/var/log/ehos"}}
      ])
      |> update_in(["spec", "containers", Access.at(0)], fn container ->
        Map.put(container, "volumeMounts", [
          %{"name" => "node-logs", "mountPath" => "/var/log/ehos"}
        ])
      end)

    path = write!(manifest, dir)
    kubectl!(["-n", "kube-system", "create", "-f", path])

    on_exit(fn -> kubectl(["-n", "kube-system", "delete", "pod", pod, "--wait=false"]) end)

    written? =
      Enum.any?(1..60, fn _attempt ->
        {log, _status} = kubectl(["-n", "kube-system", "logs", pod])
        log =~ "written" or (Process.sleep(1_000) && false)
      end)

    # A failure says whether the pod ran, and what its write answered; the line is not printed.
    if not written? do
      {status, _} = kubectl(["-n", "kube-system", "get", "pod", pod, "-o", "jsonpath={.status}"])
      {log, _} = kubectl(["-n", "kube-system", "logs", pod, "--tail=20"])
      flunk("the pod #{pod} did not write the node's file within 60 s\n#{status}\n#{log}")
    end
  end

  # A failure says which part dropped the access line: whether the ingress controller wrote it, and
  # the stores' and both collectors' state. Neither an access line, whose path can hold a token, nor
  # the store's own log, which can carry the store's key (Ehos.ClusterTelemetryStores), is printed.
  defp await_security_line(marker) do
    await_lines(@security, marker)
  rescue
    error in ExUnit.AssertionError ->
      {output, status} =
        kubectl(
          ~w(-n ehos-ingress logs -l app.kubernetes.io/name=traefik --tail=20 --prefix=false)
        )

      lines = String.split(output, "\n", trim: true)
      access = Enum.filter(lines, &access_line?/1)

      errors =
        Enum.filter(
          lines,
          &String.starts_with?(&1, [
            "error:",
            "Error from server",
            "Unable to connect to the server",
            "The connection to the server"
          ])
        )

      message =
        Enum.join(
          [
            error.message,
            "the ingress controller's last lines hold #{length(access)} access lines, this " <>
              "request's among them: #{Enum.any?(access, &String.contains?(&1, marker))}, " <>
              "where false is expected if a pod wrote the line " <>
              "(kubectl logs ended with #{status} #{Enum.join(errors, " ")})",
            Ehos.ClusterTelemetryStores.state()
          ],
          "\n"
        )

      reraise %{error | message: message}, __STACKTRACE__
  end

  defp access_line?(line), do: match?({:ok, %{"RequestPath" => _path}}, Jason.decode(line))

  # The one line holding `marker` in the applications' tenant, or a failure with the stores' and
  # the collectors' state. The store's own log, which says what it refused, is not printed: it can
  # carry the store's key (Ehos.ClusterTelemetryStores).
  defp await_cut_line(marker) do
    Enum.find_value(1..90, fn attempt ->
      if attempt > 1, do: Process.sleep(1_000)

      case lines(@applications, marker) do
        [line] -> line
        _none -> nil
      end
    end) ||
      flunk(
        "the cut line #{marker} did not reach the applications' store within 90 s\n" <>
          Ehos.ClusterTelemetryStores.state()
      )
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
  defp lines(tenant, marker), do: query(tenant, ~s("#{marker}"))

  # The proxy forwards no request without a tenant (D-233): `@default` is asked of each store
  # itself, with no headers.
  defp query(@default, logsql) do
    for store <- [@store, @platform_store, @security_store] do
      with_store(store, fn port ->
        %Req.Response{status: 200, body: body} =
          Req.get!("http://127.0.0.1:#{port}/select/logsql/query",
            params: [query: logsql, limit: 10],
            decode_body: false,
            retry: false
          )

        decode_lines(body)
      end)
    end
    |> Enum.concat()
  end

  # `tenant`, or the headers to send as they are.
  defp query(tenant, logsql) do
    headers =
      if is_list(tenant), do: tenant, else: [{"accountid", tenant}, {"projectid", "0"}]

    with_proxy(fn port ->
      %Req.Response{status: 200, body: body} =
        Req.get!("http://127.0.0.1:#{port}/select/logsql/query",
          params: [query: logsql, limit: 10],
          headers: headers,
          auth: credential("governance"),
          decode_body: false,
          retry: false
        )

      decode_lines(body)
    end)
  end

  # How many lines holding `marker` as a whole word `store` itself keeps in `tenant`, asked past the
  # proxy (D-233).
  defp stored(store, tenant, marker) do
    with_store(store, fn port ->
      %Req.Response{status: 200, body: body} =
        Req.get!("http://127.0.0.1:#{port}/select/logsql/query",
          params: [query: ~s["#{marker}" | stats count() hits]],
          headers: [{"accountid", tenant}, {"projectid", "0"}],
          decode_body: false,
          retry: false
        )

      case decode_lines(body) do
        [%{"hits" => hits}] -> String.to_integer(hits)
        [] -> 0
      end
    end)
  end

  defp decode_lines(body),
    do: body |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)

  defp with_store(store \\ @store, fun),
    do: with_port_forward(namespace(), "service/#{store}", 9428, fun)

  defp with_proxy(fun), do: with_port_forward(namespace(), "service/#{@proxy}", 8427, fun)

  # The proxy refuses a path `user`'s credential does not reach as a route it does not have. A
  # failure says what the proxy answered, and never the credential.
  defp assert_refused(port, method, path, user, opts) do
    %Req.Response{status: status, body: body} =
      Req.request!(
        method: method,
        url: "http://127.0.0.1:#{port}#{path}",
        params: Keyword.get(opts, :params, []),
        headers: Keyword.get(opts, :headers, []),
        auth: credential(user),
        decode_body: false,
        retry: false
      )

    assert status == 400 and body =~ "missing route",
           "the proxy answered #{user} on #{path} with #{status}: #{String.slice(body, 0, 200)}"
  end

  # The Basic Auth of `user`, `governance` or `collector`, with its password from the Secret.
  defp credential(user), do: {:basic, "#{user}:" <> password("#{user}-password")}

  defp today, do: Calendar.strftime(Date.utc_today(), "%Y%m%d")

  defp password(key) do
    kubectl!(["-n", namespace(), "get", "secret", @store, "-o", "jsonpath={.data.#{key}}"])
    |> last_line()
    |> Base.decode64!()
  end
end
