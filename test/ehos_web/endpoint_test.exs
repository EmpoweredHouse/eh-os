defmodule EhosWeb.EndpointTest do
  # Not async: its mocks are global, since one test serves the endpoint over a real socket, whose
  # connection's process is none the test started.
  use EhosWeb.ConnCase, async: false

  import Hammox, only: [set_mox_global: 1]

  alias EhosWeb.Endpoint
  alias Phoenix.Socket.V2.JSONSerializer

  setup :set_mox_global

  # What protects a browser on every answer that is no page of the console.
  @protecting [
    {"content-security-policy",
     "default-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"},
    {"referrer-policy", "strict-origin-when-cross-origin"},
    {"x-content-type-options", "nosniff"}
  ]

  describe "HTTP/2" do
    # EEF-CVE-2026-105659: Bandit's HTTP/2 stack is not served, so an h2c client inside the cluster
    # reaches HTTP/1.1 alone, on the endpoint and on the probes' listener.
    @tag evidence: "#492"
    test "is not served, by the endpoint's settings nor by the probes' listener" do
      assert get_in(Application.fetch_env!(:ehos, Endpoint), [:http, :http_2_options]) == [
               enabled: false
             ]

      server = start_supervised!({Bandit, Ehos.Application.health_server_options(0)})
      {:ok, {_address, port}} = ThousandIsland.listener_info(server)
      {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])

      # An HTTP/2 client with prior knowledge: the preface, then an empty SETTINGS frame.
      :ok =
        :gen_tcp.send(socket, ["PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n", <<0::24, 4, 0, 0::32>>])

      # A server that speaks HTTP/2 answers with its own SETTINGS frame; this one closes.
      assert :gen_tcp.recv(socket, 0, 2_000) == {:error, :closed}
    end
  end

  describe "the session cookie" do
    test "marks the session cookie Secure when the public address is HTTPS" do
      assert Endpoint.session_options(true)[:secure] == true
    end

    test "leaves it usable over plain HTTP in development and tests" do
      assert Endpoint.session_options(false)[:secure] == false
      assert Endpoint.session_options() == Endpoint.session_options(false)
    end

    # D-158 (#1195): another site under the console's parent domain cannot set a cookie that
    # starts with __Host-, which a browser accepts only Secure, without a Domain, at the path /.
    @tag evidence: "D-158"
    test "names the session cookie with the __Host- prefix over HTTPS" do
      assert Endpoint.session_options(true) == [
               key: "__Host-ehos_key",
               secure: true,
               store: :cookie,
               signing_salt: "G9jF6oV4",
               same_site: "Lax"
             ]
    end

    test "names it without the prefix over plain HTTP, where a browser refuses it" do
      assert Endpoint.session_options(false) == [
               key: "_ehos_key",
               secure: false,
               store: :cookie,
               signing_salt: "G9jF6oV4",
               same_site: "Lax"
             ]
    end
  end

  describe "the public address while the console ends TLS" do
    # #1206: the console names and marks its cookies from its address, also on its HTTPS listener.
    test "refuses an address that is not HTTPS while the console ends its own TLS" do
      assert {:error, "PHX_URL_SCHEME must be https while EHOS_TLS_DIR is set." <> _why} =
               Endpoint.check_tls_scheme("/etc/ehos/tls", "http")
    end

    test "accepts an HTTPS address with TLS, and any address when TLS ends in front" do
      assert Endpoint.check_tls_scheme("/etc/ehos/tls", "https") == :ok
      assert Endpoint.check_tls_scheme(nil, "http") == :ok
      assert Endpoint.check_tls_scheme(nil, "https") == :ok
    end
  end

  doctest EhosWeb.Endpoint, only: [cookie_name: 2]

  describe "the endpoint" do
    test "redirects plain HTTP before anything else once the governance plane ends TLS" do
      mock_force_ssl()

      conn = get(build_conn(), "/people/log-in")

      assert conn.status == 301
      assert get_resp_header(conn, "location") == ["https://#{Endpoint.host()}/people/log-in"]
      assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
    end

    # #847: the sockets, which Phoenix dispatches before any plug of the endpoint, are redirected too.
    test "redirects the LiveView socket's WebSocket and long-poll over plain HTTP, serving neither" do
      mock_force_ssl()

      for {method, path, status} <- [
            {:get, "/live/websocket", 301},
            {:post, "/live/longpoll", 307},
            {:get, "/live/longpoll", 301}
          ] do
        conn = dispatch(build_conn(), Endpoint, method, path, nil)

        assert conn.status == status, path
        assert get_resp_header(conn, "location") == ["https://#{Endpoint.host()}#{path}"], path
        assert get_resp_header(conn, "x-content-type-options") == ["nosniff"], path
      end
    end

    @tag evidence: "#794"
    test "protects the browser on an answer: an API's, an error's, a static file's, a socket's" do
      for {path, status} <- [
            {"/api/v1/environments/staging/landscape", 401},
            {"/api/v1/no-such-route", 401},
            {"/no-such-page", 404},
            {"/api/v1", 401},
            {"/api/environments/staging", 401},
            {"/.well-known/jwks.json", 200},
            {"/robots.txt", 200},
            {"/live/longpoll", 200}
          ] do
        # A POST with no token, so the long-poll answers without starting a session; as a
        # browser's does, it says the length of its body (EhosWeb.Plugs.LongPollBody).
        conn =
          if path == "/live/longpoll",
            do: build_conn() |> put_req_header("content-length", "0") |> post(path),
            else: get(build_conn(), path)

        assert conn.status == status, path
        assert protecting(conn.resp_headers) == @protecting, path
      end
    end

    # L7 of the penetration test of December 2026.
    @tag evidence: "#2840"
    test "protects it on an error that Phoenix renders itself, before the router and in it" do
      for {status, request} <- [
            {400,
             fn ->
               build_conn()
               |> Plug.Conn.put_req_header("content-type", "application/json")
               |> post("/api/v1/environments", "{not json")
             end},
            {406,
             fn ->
               build_conn()
               |> Plug.Conn.put_req_header("accept", "application/json")
               |> get("/people/log-in")
             end},
            {403,
             fn ->
               build_conn()
               |> Plug.Conn.put_private(:plug_skip_csrf_protection, false)
               |> post("/people/log-in", %{})
             end}
          ] do
        {^status, headers, _body} = assert_error_sent(status, request)
        assert protecting(headers) == @protecting, "#{status}"
      end
    end

    @tag evidence: "#2840"
    test "gives a page of the console its own policy in place of the one of every other answer" do
      conn = get(build_conn(), "/people/log-in")

      assert [policy] = get_resp_header(conn, "content-security-policy")
      assert policy =~ "default-src 'self'"
      assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
      assert get_resp_header(conn, "referrer-policy") == ["strict-origin-when-cross-origin"]
    end

    # Phoenix renders a parser's refusal on the conn from before the body was read, which Bandit
    # 1.13.0 refused as stale and answered 500 (#510).
    @tag evidence: "#510"
    test "answers a body too large at an ordinary path 413 over a real connection" do
      # The listener's own options, HTTP/1.1 alone among them, on a port of the test's.
      options = Keyword.merge(Endpoint.config(:http), port: 0, startup_log: false)
      server = start_supervised!({Bandit, [plug: Endpoint] ++ options})

      {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
      {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
      # Plug.Parsers.URLENCODED's default length, which the endpoint keeps.
      length = 1_000_000

      # A body one byte longer than the length, of which the client sends the length alone: the
      # server reads that much, answers 413 without waiting for the last byte, and closes with
      # nothing unread. Bytes it had not read would make the close a reset, which can discard the
      # reply before the client reads it (#2023).
      :ok =
        :gen_tcp.send(socket, [
          "POST /people/log-in HTTP/1.1\r\nhost: localhost\r\n",
          "content-type: application/x-www-form-urlencoded\r\n",
          "content-length: #{length + 1}\r\n\r\n",
          String.duplicate("a", length)
        ])

      # The whole status line, however TCP splits it.
      :ok = :inet.setopts(socket, packet: :line)
      {:ok, status_line} = :gen_tcp.recv(socket, 0, 5_000)

      assert "HTTP/1.1 413 " <> _reason = status_line
    end

    test "serves the session cookie with the session's own options" do
      conn = get(build_conn(), "/people/log-in")

      assert %{"_ehos_key" => cookie} = conn.resp_cookies
      assert Map.get(cookie, :secure, false) == Endpoint.session_options()[:secure]
    end

    @tag evidence: "D-39"
    test "bounds what one message on the LiveView socket can carry, an upload's chunk included" do
      # LiveView's default chunk, which the manifest upload uses, with room for its header.
      chunk = 64_000 + 1_024

      [{"/live", EhosWeb.LiveSocket, opts}] =
        for {"/live", _, _} = socket <- Endpoint.__sockets__(), do: socket

      frame = opts[:websocket][:max_frame_size]
      fragmented = Endpoint.config(:http)[:websocket_options][:max_fragmented_message_size]

      # D-46 says 256 KiB.
      assert is_integer(frame) and chunk <= frame and frame <= 262_144
      assert is_integer(fragmented) and chunk <= fragmented and fragmented <= 262_144
    end

    # #2306: the decode of a message has a heap of its own, set here rather than taken from
    # Phoenix's default, and room for the costliest message of 256 KiB the WebSocket takes.
    @tag evidence: "D-46"
    test "decodes the costliest message the WebSocket takes within the socket's bound" do
      [{"/live", EhosWeb.LiveSocket, opts}] =
        for {"/live", _, _} = socket <- Endpoint.__sockets__(), do: socket

      bound = opts[:max_parse_heap_size]
      assert is_integer(bound)

      # The costliest shapes measured for their size: a list of empty objects, and deep nesting.
      maps = String.duplicate("{},", div(262_144 - 64, 3) - 1) <> "{}"
      depth = div(262_144 - 64, 7)
      nested = String.duplicate(~s({"":[), depth) <> "0" <> String.duplicate("]}", depth)

      for payload <- ["[#{maps}]", nested] do
        message = ~s(["1","2","lv:1","event",#{payload}])
        assert byte_size(message) <= 262_144

        # As `Phoenix.Socket` decodes a large message: in a process with this heap at most.
        decode = fn words ->
          {pid, ref} =
            :erlang.spawn_opt(
              fn -> exit({:ok, JSONSerializer.decode!(message, opcode: :text)}) end,
              [
                :monitor,
                min_heap_size: min(div(byte_size(message), 4), div(words, 8)),
                max_heap_size: %{size: words, kill: true, error_logger: false}
              ]
            )

          assert_receive {:DOWN, ^ref, :process, ^pid, reason}, 5_000
          reason
        end

        assert {:ok, _message} = decode.(bound)
        # It is a bound: an eighth of it does not decode the same message.
        assert decode.(div(bound, 8)) == :killed
      end
    end

    test "gives the LiveView socket the same options, read when a connection arrives" do
      [{"/live", EhosWeb.LiveSocket, opts}] =
        for {"/live", _, _} = socket <- Endpoint.__sockets__(), do: socket

      for transport <- [:websocket, :longpoll] do
        assert opts[transport][:connect_info][:session] == {Endpoint, :session_options, []}
      end
    end
  end

  defp mock_force_ssl, do: Hammox.stub(EhosWeb.SettingsMock, :force_ssl?, fn -> true end)

  # D-233: anyone who reaches the console would otherwise decide how much EHOS writes to its own
  # logs at :info, which OpenBao's audit shares a limit with in the store.
  describe "what a request writes to EHOS's logs" do
    test "a request is logged at :debug", %{conn: conn} do
      handler = "endpoint-test-#{System.unique_integer([:positive])}"
      test = self()

      :ok =
        :telemetry.attach(
          handler,
          [:phoenix, :endpoint, :stop],
          fn _event, _measurements, metadata, _config ->
            send(test, {:logged_at, metadata.conn.request_path, metadata.options[:log]})
          end,
          nil
        )

      on_exit(fn -> :telemetry.detach(handler) end)

      path = "/no-such-page-#{System.unique_integer([:positive])}"
      _conn = get(conn, path)

      assert_receive {:logged_at, ^path, :debug}
    end

    test "a socket's connection is set to log at :debug, over each transport" do
      [{"/live", EhosWeb.LiveSocket, options}] =
        Enum.filter(Endpoint.__sockets__(), &match?({"/live", _module, _options}, &1))

      assert options[:websocket][:log] == :debug
      assert options[:longpoll][:log] == :debug
    end
  end

  defp protecting(headers) do
    names = Enum.map(@protecting, &elem(&1, 0))
    headers |> Enum.filter(fn {name, _value} -> name in names end) |> Enum.sort()
  end
end
