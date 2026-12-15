defmodule Ehos.GatewayTest do
  # Not async: the gateway's listener, its tunnels and its check are processes of their own that
  # call the governance plane's mock, so the mock is global.
  use Ehos.DataCase, async: false

  alias Ehos.Gateway
  alias Ehos.Gateway.{Checker, GovernanceMock, Router, Settings, Tunnels}
  alias EhosTunnel.ClientImpl, as: Client

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    Hammox.set_mox_global()
    Hammox.stub_with(Ehos.Gateway.InstanceMock, Ehos.Gateway.InstanceImpl)
    Hammox.stub_with(Ehos.Relay.InstanceMock, Ehos.Relay.InstanceImpl)

    Hammox.stub(Ehos.RateLimitMock, :hit, fn "gateway:127.0.0.1", 60_000, 60, 1 -> {:allow, 1} end)

    {server, client_ca} = certificates(dir)
    instance = echo_instance()
    relay = relay(instance)
    tunnels = :"tunnels_#{System.unique_integer([:positive])}"
    checker = :"checker_#{System.unique_integer([:positive])}"
    certificate = :"certificate_#{System.unique_integer([:positive])}"

    settings = %Settings{
      governance: "https://governance.invalid:4444",
      governance_ca: "unused",
      token_file: "unused",
      certificate: server,
      relay: "127.0.0.1",
      relay_port: relay,
      replica: "gateway-0",
      port: 0,
      max_tunnels: 2,
      health_port: 4001,
      connections_per_client: 20
    }

    start_supervised!({Tunnels, name: tunnels})

    start_supervised!(
      {Checker, settings: settings, interval: :timer.hours(1), name: checker, tunnels: tunnels}
    )

    start_supervised!({EhosWeb.TLSCertificate, directory: server, name: certificate})

    options =
      Gateway.listener_options(settings,
        transport: ThousandIsland.Transports.SSL,
        certificate: certificate,
        router: [tunnels: tunnels, checker: checker]
      )

    bandit = start_supervised!({Bandit, Keyword.put(options, :ip, :loopback)})
    {:ok, {_address, port}} = ThousandIsland.listener_info(bandit)
    key = EhosTunnel.Key.generate()
    session = Ecto.UUID.generate()

    %{
      url: "wss://localhost:#{port}#{EhosTunnel.Protocol.path(session)}",
      client_ca: client_ca,
      instance: instance,
      key: key,
      session: session,
      tunnels: tunnels,
      checker: checker,
      settings: settings
    }
  end

  test "carries bytes both ways for the session's key, to the instance the governance plane names",
       c do
    test = self()
    fingerprint = c.key |> EhosTunnel.Key.spki() |> EhosTunnel.Key.fingerprint()

    Hammox.expect(GovernanceMock, :resolve, fn _settings, session, given, _tunnel ->
      send(test, {:resolved, session, given})
      {:ok, target(c)}
    end)

    socket = connect(c)
    assert_receive {:tunnel, {:open, _tunnel}}, 5_000
    registered(c)
    :ok = :gen_tcp.send(socket, "SELECT 1")
    assert {:ok, "SELECT 1"} = :gen_tcp.recv(socket, 0, 5_000)

    session = c.session
    assert_received {:resolved, ^session, ^fingerprint}
    assert [{_tunnel, ^session}] = Tunnels.open(c.tunnels)
  end

  test "answers the governance plane's refusals with D-179's statuses and words", c do
    for {answer, refusal} <- [
          {{:error, :refused}, %{status: 403, reason: :refused, end_reason: nil}},
          {{:error, {:ended, "revoked"}}, %{status: 409, reason: :ended, end_reason: :revoked}},
          {{:error, :too_many}, %{status: 429, reason: :too_many, end_reason: nil}},
          {{:error, :unavailable}, %{status: 503, reason: :unavailable, end_reason: nil}}
        ] do
      Hammox.expect(GovernanceMock, :resolve, fn _settings, _session, _key, _tunnel -> answer end)

      _socket = connect(c)
      assert_receive {:tunnel, {:refused, _tunnel, given}}, 5_000
      assert Map.take(given, [:status, :reason, :end_reason]) == refusal
    end

    assert Tunnels.open(c.tunnels) == []
  end

  test "answers 502 when the instance cannot be reached, and reports the tunnel closed", c do
    Hammox.expect(GovernanceMock, :resolve, fn _settings, _session, _key, _tunnel ->
      {:ok, %{target(c) | port: closed_port()}}
    end)

    test = self()

    Hammox.expect(GovernanceMock, :check, fn _settings, [], closed, %DateTime{} ->
      send(test, {:checked, closed})
      {:ok, %{close: [], acknowledged: Enum.map(closed, & &1.tunnel)}}
    end)

    _socket = connect(c)

    assert_receive {:tunnel, {:refused, _tunnel, %{status: 502, reason: :instance_unreachable}}},
                   5_000

    check(c.checker)
    session = c.session
    assert_received {:checked, [%{session: ^session}]}
  end

  test "closes a session's tunnels with 4001 and its end reason when the check says so", c do
    Hammox.expect(GovernanceMock, :resolve, fn _settings, _session, _key, _tunnel ->
      {:ok, target(c)}
    end)

    Hammox.expect(GovernanceMock, :check, fn _settings, [%{session: session}], [], %DateTime{} ->
      {:ok, %{close: [{session, "revoked"}], acknowledged: []}}
    end)

    _socket = connect(c)
    assert_receive {:tunnel, {:open, _tunnel}}, 5_000
    registered(c)

    check(c.checker)

    assert_receive {:tunnel, {:closed, _tunnel, %{code: 4001, end_reason: :revoked}}}, 5_000
  end

  test "reports a resolved tunnel open while it connects to the instance, and closes it if its session ends then",
       c do
    test = self()

    Hammox.expect(GovernanceMock, :resolve, fn _settings, _session, _key, _tunnel ->
      {:ok, target(c)}
    end)

    Hammox.expect(Ehos.Gateway.InstanceMock, :connect, fn relay, host, port, timeout ->
      send(test, {:connecting, self()})
      assert_receive :connect, 5_000
      Ehos.Gateway.InstanceImpl.connect(relay, host, port, timeout)
    end)

    session = c.session

    Hammox.expect(GovernanceMock, :check, fn _settings, open, [], %DateTime{} ->
      send(test, {:checked, open})
      {:ok, %{close: [{session, "revoked"}], acknowledged: []}}
    end)

    _socket = connect(c)
    assert_receive {:connecting, router}, 5_000

    check(c.checker)
    assert_received {:checked, [%{session: ^session}]}

    send(router, :connect)
    assert_receive {:tunnel, {:closed, _tunnel, %{code: 4001, end_reason: :revoked}}}, 5_000
  end

  test "keeps open tunnels while the governance plane does not answer its check", c do
    Hammox.expect(GovernanceMock, :resolve, fn _settings, _session, _key, _tunnel ->
      {:ok, target(c)}
    end)

    Hammox.expect(GovernanceMock, :check, fn _settings, _open, _closed, %DateTime{} ->
      {:error, :unavailable}
    end)

    socket = connect(c)
    assert_receive {:tunnel, {:open, _tunnel}}, 5_000
    check(c.checker)

    :ok = :gen_tcp.send(socket, "still")
    assert {:ok, "still"} = :gen_tcp.recv(socket, 0, 5_000)
  end

  test "refuses past the replica's bound before asking the governance plane", c do
    Hammox.expect(GovernanceMock, :resolve, 2, fn _settings, _session, _key, _tunnel ->
      {:ok, target(c)}
    end)

    # Three upgrades at the same time for two places: the third is refused before the governance
    # plane hears of it (#2229).
    _sockets = for _ <- 1..3, do: connect(c)

    events =
      for _ <- 1..3 do
        assert_receive {:tunnel, event}, 5_000
        event
      end

    assert events |> Enum.map(&elem(&1, 0)) |> Enum.frequencies() == %{open: 2, refused: 1}

    assert [{:refused, _tunnel, %{status: 429, reason: :too_many}}] =
             for({:refused, _, _} = e <- events, do: e)

    registered(c, 2)
    assert Tunnels.count(c.tunnels) == 2
  end

  test "refuses a source address past its bound before asking the governance plane", c do
    Hammox.stub(Ehos.RateLimitMock, :hit, fn _key, _window, _limit, _increment ->
      {:deny, 1_000}
    end)

    Hammox.expect(GovernanceMock, :resolve, 0, fn _settings, _session, _key, _tunnel ->
      {:ok, target(c)}
    end)

    _socket = connect(c)
    assert_receive {:tunnel, {:refused, _tunnel, %{status: 429, reason: :too_many}}}, 5_000
  end

  test "refuses a handshake without a client certificate", c do
    %URI{port: port} = URI.parse(c.url)

    assert {:error, _alert} =
             :ssl.connect(~c"localhost", port,
               versions: [:"tlsv1.3"],
               verify: :verify_peer,
               cacerts: c.client_ca,
               server_name_indication: ~c"localhost",
               active: false
             )
             |> then(fn
               {:ok, tls} -> :ssl.recv(tls, 0, 5_000)
               error -> error
             end)
  end

  test "refuses an upgrade WebSockAdapter would refuse before it reserves a slot" do
    Hammox.expect(GovernanceMock, :resolve, 0, fn _settings, _session, _key, _tunnel ->
      {:error, :refused}
    end)

    certificate = EhosTunnel.Certificate.self_signed(EhosTunnel.Key.generate())

    conn =
      Plug.Test.conn(:get, "/v1/sessions/#{Ecto.UUID.generate()}/tunnel")
      |> Plug.Test.put_peer_data(%{address: {127, 0, 0, 1}, port: 50_000, ssl_cert: certificate})
      |> Plug.Conn.put_req_header("upgrade", "websocket")
      |> Plug.Conn.put_req_header("sec-websocket-protocol", "ehos-tunnel.v1")
      |> Router.call(
        Router.init(
          settings: %Settings{
            governance: "",
            governance_ca: "",
            token_file: "",
            certificate: "",
            relay: "r",
            relay_port: 5433,
            replica: "g",
            port: 8443,
            health_port: 4001,
            max_tunnels: 500,
            connections_per_client: 20
          }
        )
      )

    assert conn.status == 400
    assert JSON.decode!(conn.resp_body)["error"]["reason"] == "malformed"
  end

  test "closes a tunnel with 1009 when a frame is past 1 MiB, and takes the frame at 1 MiB", c do
    Hammox.expect(GovernanceMock, :resolve, 2, fn _settings, _session, _key, _tunnel ->
      {:ok, target(c)}
    end)

    {conn, ref, websocket} = upgraded(c)
    at_bound = :binary.copy("a", EhosTunnel.Protocol.max_frame_size())
    {conn, websocket} = send_frame(conn, ref, websocket, {:binary, at_bound})
    assert answer(conn, ref, websocket, byte_size(at_bound)) == {:binary, at_bound}

    # Only the header of the frame past the bound: the gateway refuses on the header alone. Were
    # the payload sent too, the gateway would close with it unread, and the TCP reset that follows
    # can drop its close frame before the client reads it.
    {conn, ref, websocket} = upgraded(c)
    header = <<1::1, 0::3, 2::4, 1::1, 127::7, byte_size(at_bound) + 1::64, 0::32>>
    {:ok, conn} = Mint.WebSocket.stream_request_body(conn, ref, header)

    assert answer(conn, ref, websocket, 1) == {:close, 1009}
  end

  test "refuses an upgrade without the subprotocol #{EhosTunnel.Protocol.subprotocol()} before it reserves a slot",
       c do
    test = self()

    Hammox.expect(GovernanceMock, :resolve, 1, fn _settings, _session, _key, _tunnel ->
      send(test, :resolved)
      {:error, :refused}
    end)

    without =
      Router.call(upgrade_conn([]), Router.init(settings: router_settings(), tunnels: c.tunnels))

    assert {without.status, JSON.decode!(without.resp_body)["error"]["message"]} ==
             {400, "Open a WebSocket with the subprotocol ehos-tunnel.v1."}

    refute_received :resolved

    # The same upgrade with the subprotocol reaches the governance plane.
    with_it =
      Router.call(
        upgrade_conn([{"sec-websocket-protocol", "ehos-tunnel.v1"}]),
        Router.init(settings: router_settings(), tunnels: c.tunnels)
      )

    assert with_it.status == 403
    assert_received :resolved
  end

  test "refuses a request that is not a tunnel's" do
    conn = Plug.Test.conn(:get, "/v1/sessions/not-one/tunnel")

    conn =
      Router.call(
        conn,
        Router.init(
          settings: %Settings{
            governance: "",
            governance_ca: "",
            token_file: "",
            certificate: "",
            relay: "r",
            relay_port: 5433,
            replica: "g",
            port: 8443,
            health_port: 4001,
            max_tunnels: 500,
            connections_per_client: 20
          }
        )
      )

    assert conn.status == 400
    assert JSON.decode!(conn.resp_body)["error"]["reason"] == "malformed"
  end

  # A WebSocket upgrade WebSockAdapter accepts, from a client with a certificate, over HTTP/1.1.
  defp upgrade_conn(protocol) do
    certificate = EhosTunnel.Certificate.self_signed(EhosTunnel.Key.generate())

    Enum.reduce(
      [
        {"connection", "upgrade"},
        {"upgrade", "websocket"},
        {"sec-websocket-version", "13"},
        {"sec-websocket-key", Base.encode64(:crypto.strong_rand_bytes(16))} | protocol
      ],
      Plug.Test.conn(:get, "/v1/sessions/#{Ecto.UUID.generate()}/tunnel")
      |> Plug.Test.put_peer_data(%{address: {127, 0, 0, 1}, port: 50_000, ssl_cert: certificate})
      # Plug.Test keeps the host apart; a server gives it as a header too.
      |> Map.update!(:req_headers, &[{"host", "localhost"} | &1]),
      fn {name, value}, conn -> Plug.Conn.put_req_header(conn, name, value) end
    )
  end

  defp router_settings do
    %Settings{
      governance: "",
      governance_ca: "",
      token_file: "",
      certificate: "",
      relay: "r",
      relay_port: 5433,
      replica: "g",
      port: 8443,
      health_port: 4001,
      max_tunnels: 500,
      connections_per_client: 20
    }
  end

  # A tunnel opened with Mint directly, so a test can send a frame `ehosctl` never sends.
  defp upgraded(c) do
    %URI{port: port, path: path} = URI.parse(c.url)

    {:ok, conn} =
      Mint.HTTP.connect(:https, "localhost", port,
        protocols: [:http1],
        transport_opts:
          [versions: [:"tlsv1.3"], verify: :verify_peer, cacerts: c.client_ca] ++
            EhosTunnel.Certificate.ssl_options(EhosTunnel.Certificate.self_signed(c.key), c.key)
      )

    {:ok, conn, ref} =
      Mint.WebSocket.upgrade(:wss, conn, path, [{"sec-websocket-protocol", "ehos-tunnel.v1"}])

    {conn, status, headers} = upgrade_answer(conn, ref, nil, [])
    {:ok, conn, websocket} = Mint.WebSocket.new(conn, ref, status, headers)
    {conn, ref, websocket}
  end

  defp upgrade_answer(conn, ref, status, headers) do
    {conn, responses} = next(conn)

    {status, headers, done} =
      Enum.reduce(responses, {status, headers, false}, fn
        {:status, ^ref, given}, {_status, headers, done} -> {given, headers, done}
        {:headers, ^ref, given}, {status, _headers, done} -> {status, given, done}
        {:done, ^ref}, {status, headers, _done} -> {status, headers, true}
        _other, acc -> acc
      end)

    if done, do: {conn, status, headers}, else: upgrade_answer(conn, ref, status, headers)
  end

  # The next responses on this connection; a message that is not its own is dropped.
  defp next(conn) do
    receive do
      message ->
        case Mint.WebSocket.stream(conn, message) do
          {:ok, conn, responses} -> {conn, responses}
          :unknown -> next(conn)
        end
    after
      5_000 -> flunk("the gateway sent nothing more")
    end
  end

  defp send_frame(conn, ref, websocket, frame) do
    {:ok, websocket, data} = Mint.WebSocket.encode(websocket, frame)
    {:ok, conn} = Mint.WebSocket.stream_request_body(conn, ref, data)
    {conn, websocket}
  end

  # What the gateway sends back: the bytes of its binary frames, until `size` of them, or a close.
  # The connection is closed then, so a test can open another.
  defp answer(conn, ref, websocket, size, bytes \\ <<>>) do
    {conn, responses} = next(conn)
    data = for {:data, ^ref, data} <- responses, into: <<>>, do: data
    {:ok, websocket, frames} = Mint.WebSocket.decode(websocket, data)
    bytes = for {:binary, read} <- frames, into: bytes, do: read

    case for({:close, code, _text} <- frames, do: code) do
      [code | _] -> closed(conn, {:close, code})
      [] when byte_size(bytes) >= size -> closed(conn, {:binary, bytes})
      [] -> answer(conn, ref, websocket, size, bytes)
    end
  end

  defp closed(conn, answer) do
    {:ok, _conn} = Mint.HTTP.close(conn)
    answer
  end

  # The client hears of the upgrade a moment before the tunnel's process marks its place open.
  defp registered(c, count \\ 1, tries \\ 50) do
    cond do
      length(Tunnels.open(c.tunnels)) >= count ->
        :ok

      tries == 0 ->
        flunk("#{length(Tunnels.open(c.tunnels))} of #{count} tunnels open")

      true ->
        Process.sleep(10)
        registered(c, count, tries - 1)
    end
  end

  # One local connection through a client of the gateway: `ehosctl`'s own (D-180).
  defp connect(c) do
    test = self()

    {:ok, listener} =
      Client.listen(
        url: c.url,
        key: c.key,
        cacerts: c.client_ca,
        on_event: fn event -> send(test, {:tunnel, event}) end
      )

    {:ok, socket} =
      :gen_tcp.connect(~c"127.0.0.1", Client.port(listener), [:binary, active: false])

    socket
  end

  defp target(c) do
    %{
      host: "127.0.0.1",
      port: c.instance,
      expires_at: DateTime.add(DateTime.utc_now(), 3_600, :second)
    }
  end

  # D-194: the data relay in front of the instance, as the chart runs it, for this one instance.
  defp relay(instance) do
    options =
      %Ehos.Relay.Settings{
        instances: ["127.0.0.1"],
        instance_port: instance,
        port: 0,
        health_port: 4001,
        max_connections: 10
      }
      |> Ehos.Relay.listener_options()
      |> Keyword.put(:transport_options, ip: {127, 0, 0, 1})

    relay = start_supervised!({ThousandIsland, options}, id: :relay)
    {:ok, {_address, port}} = ThousandIsland.listener_info(relay)
    port
  end

  # An instance that sends back what it is sent.
  defp echo_instance do
    {:ok, listen} =
      :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])

    {:ok, port} = :inet.port(listen)
    accept = fn accept -> echo_accept(listen, accept) end
    # Linked to the test, so it and the listener it owns end with it.
    pid = spawn_link(fn -> accept.(accept) end)
    :ok = :gen_tcp.controlling_process(listen, pid)
    port
  end

  defp echo_accept(listen, accept) do
    case :gen_tcp.accept(listen) do
      {:ok, socket} ->
        pid = spawn(fn -> echo(socket) end)
        :ok = :gen_tcp.controlling_process(socket, pid)
        accept.(accept)

      {:error, _closed} ->
        :ok
    end
  end

  defp echo(socket) do
    case :gen_tcp.recv(socket, 0) do
      {:ok, data} ->
        :ok = :gen_tcp.send(socket, data)
        echo(socket)

      {:error, _closed} ->
        :ok
    end
  end

  defp closed_port do
    {:ok, listen} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(listen)
    :ok = :gen_tcp.close(listen)
    port
  end

  # The gateway's certificate for localhost, from a CA the client trusts, as the console's would be.
  defp certificates(dir) do
    san = {:Extension, {2, 5, 29, 17}, false, [{:dNSName, ~c"localhost"}]}

    data =
      :public_key.pkix_test_data(%{
        server_chain: %{
          root: [key: {:namedCurve, :secp256r1}, digest: :sha256],
          peer: [digest: :sha256, key: {:namedCurve, :secp256r1}, extensions: [san]]
        },
        client_chain: %{
          root: [key: {:namedCurve, :secp256r1}, digest: :sha256],
          peer: [digest: :sha256, key: {:namedCurve, :secp256r1}]
        }
      })

    server = data[:server_config]
    {:ECPrivateKey, key} = server[:key]
    directory = Path.join(dir, "gateway-tls")
    File.mkdir_p!(directory)

    File.write!(
      Path.join(directory, "tls.crt"),
      :public_key.pem_encode([{:Certificate, server[:cert], :not_encrypted}])
    )

    File.write!(
      Path.join(directory, "tls.key"),
      :public_key.pem_encode([{:ECPrivateKey, key, :not_encrypted}])
    )

    {directory, data[:client_config][:cacerts]}
  end

  # A check now, as its timer would run it, waited for.
  defp check(checker) do
    send(checker, :check)
    _state = :sys.get_state(checker)
    :ok
  end
end
