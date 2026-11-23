defmodule Ehos.Cluster.DataGatewayTest do
  # D-149's tunnel, on the local cluster (#1623): a person's client reaches the session's instance
  # through the data gateway at data.<host>, with `ehosctl`'s own client (D-180), the session's
  # key and the gateway CA EHOS hands out (D-181), and signs in with TLS end to end against the
  # data CA EHOS handed out, so the gateway carries what it cannot read. A tunnel closes within the
  # gateway's check of fifteen seconds when the session ends through EHOS's API, with 4001 and the
  # end reason, and a new one is refused then; the same holds when its person loses the role
  # binding, which ends the session as revoked (FM-20). It keeps an open tunnel while the governance
  # plane is stopped, and refuses a new one then. A session's role signs in through the gateway
  # alone: from a pod of an application bound to the same instance, the instance refuses it (D-194).
  #
  # The people are ledger's readers in production, bound and given credentials in the governance
  # pod (test/support/cluster/data_gateway_people.exs). Not async: a test stops the governance plane.
  use Ehos.ClusterCase, async: false

  alias EhosTunnel.ClientImpl, as: Client
  alias EhosTunnel.Protocol

  @moduletag evidence: "D-149"
  @moduletag timeout: :timer.minutes(10)

  @governance ["-n", "ehos-system", "deployment/ehos-governance"]
  # The gateway's check runs every fifteen seconds; a close reaches the client a moment after.
  @check_ms 20_000

  setup_all do
    _deployed = Ehos.FirstDeployment.deploy!()

    %{"readers" => readers} =
      governance_eval!("test/support/cluster/data_gateway_people.exs", "DATA_GATEWAY_PEOPLE",
        run: System.system_time(:microsecond),
        count: 7
      )

    %{readers: readers}
  end

  setup context do
    # Each test takes a reader of its own, so one open session does not refuse the next.
    reader = Enum.at(context.readers, context.index)
    key = EhosTunnel.Key.generate()
    password = random(32)
    {201, %{"session" => session}} = open(reader["token"], key, password)
    on_exit(fn -> api(reader["token"], :delete, "/api/v1/sessions/#{session["id"]}") end)
    %{reader: reader, key: key, password: password, session: session}
  end

  @tag index: 0
  test "carries a session's TLS sign-in to its instance, for the session's key", c do
    assert c.session["tunnel"]["protocol"] == "ehos-tunnel.v1"
    assert c.session["tunnel"]["url"] =~ ~r{\Awss://data\.ehos\.localhost/v1/sessions/}

    assert %{"host" => "shared-rw.ehos-data.svc", "port" => 5432, "name" => "apps"} =
             c.session["database"]

    {port, _listener} = tunnel(c, c.key)
    conn = sign_in(c, port)
    assert_receive {:tunnel, {:open, _tunnel}}
    assert {:ok, %Postgrex.Result{rows: [[1]]}} = Postgrex.query(conn, "SELECT 1", [])
  end

  @tag index: 1
  test "refuses another key, a malformed identifier, one that is no session's, and an ended session",
       c do
    refused(tunnel(c, EhosTunnel.Key.generate()))
    assert_receive {:tunnel, {:refused, _tunnel, %{status: 403, reason: :refused}}}, 15_000

    refused(tunnel(with_url(c, other_url(c)), c.key))
    assert_receive {:tunnel, {:refused, _tunnel, %{status: 403, reason: :refused}}}, 15_000

    refused(
      tunnel(
        with_url(c, String.replace(c.session["tunnel"]["url"], c.session["id"], "not-one")),
        c.key
      )
    )

    assert_receive {:tunnel, {:refused, _tunnel, %{status: 400, reason: :malformed}}}, 15_000

    {200, _ended} = api(c.reader["token"], :delete, "/api/v1/sessions/#{c.session["id"]}")
    refused(tunnel(c, c.key))

    assert_receive {:tunnel,
                    {:refused, _tunnel, %{status: 409, reason: :ended, end_reason: :ended}}},
                   15_000
  end

  @tag index: 1
  test "refuses a handshake without a client certificate, and plain HTTP", c do
    [{:Certificate, gateway_ca, :not_encrypted}] =
      :public_key.pem_decode(c.session["gatewayCa"]["certificate"])

    %URI{host: host} = URI.parse(c.session["tunnel"]["url"])

    refused =
      case :ssl.connect(
             String.to_charlist(host),
             443,
             [
               versions: [:"tlsv1.3"],
               verify: :verify_peer,
               cacerts: [gateway_ca],
               server_name_indication: String.to_charlist(host),
               active: false
             ],
             10_000
           ) do
        {:ok, tls} -> :ssl.recv(tls, 0, 5_000)
        error -> error
      end

    # A timeout would mean the handshake was accepted and the gateway sent nothing: no refusal.
    assert {:error, reason} = refused
    refute reason == :timeout

    # The HTTP entry point upgrades nothing for the gateway's name, even a valid WebSocket
    # upgrade: no tunnel without TLS.
    path = URI.parse(c.session["tunnel"]["url"]).path

    upgrade = [
      connection: "upgrade",
      upgrade: "websocket",
      "sec-websocket-version": "13",
      "sec-websocket-key": Base.encode64(:crypto.strong_rand_bytes(16)),
      "sec-websocket-protocol": Protocol.subprotocol()
    ]

    refute match?(
             {:ok, %Req.Response{status: 101}},
             Req.get("http://#{host}#{path}", headers: upgrade, retry: false, redirect: false)
           )
  end

  @tag index: 2
  test "a tunnel closes within fifteen seconds of the session ending through EHOS's API, and a new one is refused",
       c do
    {port, _listener} = tunnel(c, c.key)
    # Signed in, since with nothing sent the instance closes the gateway's connection after its
    # authentication_timeout of 5 seconds, and the tunnel with it, whether the session ends or not.
    conn = sign_in(c, port)
    assert_receive {:tunnel, {:open, _tunnel}}
    # The tunnel still carries a statement at the last moment before the end.
    assert {:ok, %Postgrex.Result{rows: [[1]]}} = Postgrex.query(conn, "SELECT 1", [])

    {200, _ended} = api(c.reader["token"], :delete, "/api/v1/sessions/#{c.session["id"]}")

    # The end has the operator remove the session's role, which CloudNativePG drops, and the
    # keeper's next sweep ends the backend, often before the gateway's check finds the end: the
    # gateway then asks its check whether the session ended before it closes, so the client is
    # told the end reason either way (#1653). The gateway then refuses a new tunnel for the
    # session's end.
    assert_receive {:tunnel, {:closed, _tunnel, close}}, @check_ms
    assert {close.code, close.end_reason} == {4001, :ended}
    {:ok, _again} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])

    assert {:refused, _tunnel, %{status: 409, reason: :ended, end_reason: :ended}} =
             receive_event()
  end

  @tag index: 3
  @tag evidence: "FM-20"
  test "closes the tunnel within fifteen seconds of the person's binding being removed", c do
    {port, _listener} = tunnel(c, c.key)
    _conn = sign_in(c, port)
    assert_receive {:tunnel, {:open, _tunnel}}

    governance_eval!("test/support/cluster/data_gateway_unbind.exs", "DATA_GATEWAY_UNBOUND",
      binding: c.reader["binding"]
    )

    # Each pass of EHOS's session watch, every ten seconds, ends a session whose person no longer
    # holds the role binding as revoked, often before the gateway's check finds it; the keeper then
    # ends the backend, and the gateway asks its check whether the session ended before it closes,
    # as when the session ends through the API (#1653): the close carries the end reason either
    # way, as do EHOS's API and the gateway's refusal of a new tunnel.
    assert_receive {:tunnel, {:closed, _tunnel, close}}, @check_ms
    assert {close.code, close.end_reason} == {4001, :revoked}

    # A check that finds the session unheld closes with 4001 at once, and ends the session a
    # moment after.
    await("the session did not end as revoked", 10, fn ->
      match?(
        {200, %{"session" => %{"state" => "ended", "end_reason" => "revoked"}}},
        api(c.reader["token"], :get, "/api/v1/sessions/#{c.session["id"]}")
      )
    end)

    # Postgrex's pool reconnects once the tunnel closes, so the refusal this reads may be that
    # reconnection's rather than this connection's: either is the gateway's answer to a new tunnel.
    {:ok, _again} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])

    assert {:refused, _tunnel, %{status: 409, reason: :ended, end_reason: :revoked}} =
             receive_event()
  end

  @tag index: 4
  test "gives a session three tunnels at once, through every replica, and refuses a fourth", c do
    {port, _listener} = tunnel(c, c.key)

    sockets =
      for _ <- 1..6 do
        {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
        socket
      end

    events = for _ <- sockets, do: receive_event()
    assert Enum.count(events, &match?({:open, _}, &1)) == 3
    assert Enum.count(events, &match?({:refused, _, %{status: 429}}, &1)) == 3
  end

  # It puts EHOS back, ready, before the next test, whichever runs next. Its waits for the pods to
  # go, the gateway's check, the rollout and EHOS's API add up to more than the module's 10
  # minutes at their bounds, so it has 15.
  @tag index: 5
  @tag timeout: :timer.minutes(15)
  test "keeps an open tunnel while the governance plane is stopped, and refuses a new one", c do
    {port, _listener} = tunnel(c, c.key)
    conn = sign_in(c, port)
    assert_receive {:tunnel, {:open, _tunnel}}

    replicas = kubectl!(["get", "-o", "jsonpath={.spec.replicas}" | @governance]) |> last_line()

    try do
      kubectl!(["scale", "--replicas=0" | @governance])

      kubectl!([
        "-n",
        "ehos-system",
        "wait",
        "--for=delete",
        "pod",
        "-l",
        "app.kubernetes.io/component=governance",
        "--timeout=2m"
      ])

      # Past a check of the gateway's, which the governance plane does not answer: the same
      # connection still answers.
      Process.sleep(@check_ms)
      assert {:ok, %Postgrex.Result{rows: [[1]]}} = Postgrex.query(conn, "SELECT 1", [])

      refused(tunnel(c, c.key))
      assert_receive {:tunnel, {:refused, _tunnel, %{status: 503, reason: :unavailable}}}, 25_000
    after
      kubectl!(["scale", "--replicas=#{replicas}" | @governance])
      kubectl!(["rollout", "status", "--timeout=5m" | @governance])
      # A finished rollout does not say that Traefik reaches the new pods yet: until it does, it
      # closes a new connection, "socket closed" (#1801). The session's end below, and the next
      # test's setup, need EHOS's API to answer.
      await("EHOS's API to answer after the governance plane came back", 60, fn ->
        answers?(c.reader["token"])
      end)
    end
  end

  # A local connection to the client's port, which makes it open its tunnel: nothing is sent, so
  # the gateway's answer is all the test waits for.
  defp refused({port, _listener}) do
    {:ok, _socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
    :ok
  end

  defp with_url(c, url), do: %{c | session: put_in(c.session, ["tunnel", "url"], url)}

  defp receive_event do
    receive do
      {:tunnel, {:open, _} = event} -> event
      {:tunnel, {:refused, _, _} = event} -> event
    after
      30_000 -> flunk("a tunnel neither opened nor was refused")
    end
  end

  # `ehosctl`'s client, verifying the gateway against the gateway CA the session's answer carried,
  # and nothing else (D-181).
  defp tunnel(c, key) do
    test = self()

    [{:Certificate, gateway_ca, :not_encrypted}] =
      :public_key.pem_decode(c.session["gatewayCa"]["certificate"])

    {:ok, listener} =
      Client.listen(
        url: c.session["tunnel"]["url"],
        key: key,
        cacerts: [gateway_ca],
        on_event: fn event -> send(test, {:tunnel, event}) end
      )

    {Client.port(listener), listener}
  end

  # A sign-in over one tunnel, verifying the instance's certificate and its name against the data
  # CA the session's answer carried: TLS runs end to end inside the tunnel. The connection stays
  # open, so the tunnel does, until the test ends or the gateway closes the tunnel. The connection
  # stops when the tunnel closes (`backoff_type: :stop`), so it is a temporary child of the test's
  # supervisor, not linked to the test: a close the test waits for must not end the test. Starting
  # answers before the connection is made, so the sign-in is proven by a first query, which waits
  # for it.
  defp sign_in(c, port) do
    [{:Certificate, ca, :not_encrypted}] =
      :public_key.pem_decode(c.session["dataCa"]["certificate"])

    # A failed start's error carries the child's spec, the password with it: only its reason is shown.
    conn =
      case start_supervised(
             {Postgrex,
              hostname: "127.0.0.1",
              port: port,
              username: c.session["database"]["user"],
              password: c.password,
              database: c.session["database"]["name"],
              ssl: [
                verify: :verify_peer,
                cacerts: [ca],
                server_name_indication: String.to_charlist(c.session["database"]["host"])
              ],
              pool_size: 1,
              backoff_type: :stop,
              queue_target: 10_000,
              queue_interval: 20_000},
             restart: :temporary
           ) do
        {:ok, conn} ->
          conn

        {:error, {reason, _child}} ->
          flunk("The connection did not start: #{Exception.format_exit(reason)}")
      end

    {:ok, %Postgrex.Result{rows: [[1]]}} = Postgrex.query(conn, "SELECT 1", [])
    conn
  end

  # D-194 (#1707): the instance's pg_hba admits a session's role from the data relay's pods alone.
  # From a pod of ledger, bound to the same instance, it refuses the session's role before it asks
  # for a password, while another role reaches the password check from there: the refusal is the
  # session's role's, not the network's. The password is wrong on purpose there; through the
  # gateway, the same role signs in with its own.
  @tag index: 6
  @tag :tmp_dir
  @tag evidence: "D-194"
  test "admits a session's role through the gateway, and refuses it from an application's pod",
       c do
    {port, _listener} = tunnel(c, c.key)
    conn = sign_in(c, port)
    assert {:ok, %Postgrex.Result{rows: [[1]]}} = Postgrex.query(conn, "SELECT 1", [])

    role = c.session["database"]["user"]
    target = pod_ip!("ehos-data", "cnpg.io/cluster=shared,cnpg.io/instanceRole=primary")

    output =
      probe(
        "ehos-env-production",
        target,
        5432,
        c.tmp_dir,
        %{"ehos.empowered.house/application" => "ledger"},
        as: replicaset_controller(),
        script: sign_in_script(target, [role, "someone"]),
        # EHOS's release, started to run one script.
        memory: "512Mi"
      )

    assert output =~ "#{role}=invalid_authorization_specification"
    assert output =~ "someone=invalid_password"
  end

  # Signs in to apps at `target` as each of `roles` with a password none has, over TLS, with
  # Postgrex in EHOS's own image, and prints `<role>=<PostgreSQL's error code>` for each: 28000,
  # invalid_authorization_specification, is pg_hba's refusal; 28P01, invalid_password, the
  # password check. The role it runs as only lets the release start.
  defp sign_in_script(target, roles) do
    """
    cat > /tmp/sign_in.exs <<'EXS'
    {:ok, _started} = Application.ensure_all_started(:postgrex)

    for role <- #{inspect(roles)} do
      outcome =
        case Postgrex.Protocol.connect(
               hostname: #{inspect(target)},
               port: 5432,
               database: "apps",
               username: role,
               password: "not-the-password",
               ssl: [verify: :verify_none],
               types: Postgrex.DefaultTypes,
               connect_timeout: 5_000
             ) do
          {:ok, _state} -> "signed-in"
          {:error, %Postgrex.Error{postgres: %{code: code}}} -> Atom.to_string(code)
          {:error, error} -> "failed:" <> Exception.message(error)
        end

      IO.puts(role <> "=" <> outcome)
    end
    EXS
    EHOS_ROLE=relay /app/bin/ehos eval 'Code.eval_file("/tmp/sign_in.exs")'
    """
  end

  defp other_url(c),
    do: String.replace(c.session["tunnel"]["url"], c.session["id"], Ecto.UUID.generate())

  defp open(token, key, password) do
    api(token, :post, "/api/v1/applications/ledger/environments/production/sessions", %{
      "level" => "read",
      "verifier" => scram_verifier(password),
      "publicKey" => EhosTunnel.Key.public_key(key),
      "ttl" => 900
    })
  end

  # Never a bare match on the response: its error would print the token.
  defp api(token, method, path, body \\ nil) do
    opts = [
      method: method,
      headers: [{"authorization", "Bearer #{token}"}, {"content-type", "application/json"}],
      receive_timeout: 90_000,
      retry: false
    ]

    opts = if body, do: Keyword.put(opts, :body, Jason.encode!(body)), else: opts

    case request(path, opts) do
      {:ok, %Req.Response{status: status, body: body}} -> {status, body}
      {:error, exception} -> flunk("#{method} #{path} failed: #{Exception.message(exception)}")
    end
  end

  # Whether EHOS's API answers the person, for a wait: a connection Traefik closes because no
  # backend answers yet is a "no", not a failure. Its bound is short, so that 60 tries
  # take at most about 3 minutes.
  defp answers?(token) do
    match?(
      {:ok, %Req.Response{status: 200}},
      request("/api/v1/me/roles",
        headers: [{"authorization", "Bearer #{token}"}],
        receive_timeout: 2_000,
        retry: false
      )
    )
  end

  defp scram_verifier(password) do
    salt = :crypto.strong_rand_bytes(16)
    iterations = 4096
    salted = :crypto.pbkdf2_hmac(:sha256, password, salt, iterations, 32)
    stored = :crypto.hash(:sha256, :crypto.mac(:hmac, :sha256, salted, "Client Key"))
    server = :crypto.mac(:hmac, :sha256, salted, "Server Key")

    "SCRAM-SHA-256$#{iterations}:#{Base.encode64(salt)}$" <>
      "#{Base.encode64(stored)}:#{Base.encode64(server)}"
  end

  defp random(length),
    do:
      (length * 5)
      |> div(8)
      |> Kernel.+(1)
      |> :crypto.strong_rand_bytes()
      |> Base.encode32(case: :lower, padding: false)
      |> binary_part(0, length)
end
