defmodule EhosWeb.EndpointTest do
  # Changes the application's environment for ForceSSL, so not async.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Plug.Conn, only: [get_resp_header: 2]

  alias EhosWeb.Endpoint

  @endpoint Endpoint

  setup do
    mock_settings()
    :ok
  end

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
      assert {:error, :closed} = :gen_tcp.recv(socket, 0, 2_000)
    end
  end

  describe "session_options/1" do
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

  describe "check_tls_scheme/2" do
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
      Application.put_env(:ehos, EhosWeb.Plugs.ForceSSL, enabled: true)
      on_exit(fn -> Application.delete_env(:ehos, EhosWeb.Plugs.ForceSSL) end)

      conn = get(build_conn(), "/people/log-in")

      assert conn.status == 301
      assert get_resp_header(conn, "location") == ["https://#{Endpoint.host()}/people/log-in"]
      assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
    end

    # #847: the sockets, which Phoenix dispatches before any plug of the endpoint, are redirected too.
    test "redirects the LiveView socket's WebSocket and long-poll over plain HTTP, serving neither" do
      Application.put_env(:ehos, EhosWeb.Plugs.ForceSSL, enabled: true)
      on_exit(fn -> Application.delete_env(:ehos, EhosWeb.Plugs.ForceSSL) end)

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
    test "tells the browser not to sniff an answer: an API's, a page's, a static file's, a socket's" do
      for {path, status} <- [
            {"/api/v1/environments/staging/landscape", 401},
            {"/api/v1/no-such-route", 401},
            {"/no-such-page", 404},
            {"/api/v1", 401},
            {"/api/environments/staging", 401},
            {"/.well-known/jwks.json", 200},
            {"/robots.txt", 200},
            {"/people/log-in", 200},
            {"/live/longpoll", 200}
          ] do
        # A POST with no token, so the long-poll answers without starting a session.
        conn =
          if path == "/live/longpoll",
            do: post(build_conn(), path),
            else: get(build_conn(), path)

        assert conn.status == status, path
        assert get_resp_header(conn, "x-content-type-options") == ["nosniff"], path
      end
    end

    @tag evidence: "#794"
    test "tells it the same on an error raised before the router, which Phoenix renders itself" do
      {400, headers, _body} =
        assert_error_sent(400, fn ->
          build_conn()
          |> Plug.Conn.put_req_header("content-type", "application/json")
          |> post("/api/v1/environments", "{not json")
        end)

      assert {"x-content-type-options", "nosniff"} in headers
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
      # One byte more than Plug.Parsers' default length, which the endpoint keeps.
      body = String.duplicate("a", 8_000_001)

      # The server may answer and close before the whole body is written.
      _sent =
        :gen_tcp.send(socket, [
          "POST /people/log-in HTTP/1.1\r\nhost: localhost\r\n",
          "content-type: application/x-www-form-urlencoded\r\n",
          "content-length: #{byte_size(body)}\r\n\r\n",
          body
        ])

      # The whole status line, however TCP splits it.
      :ok = :inet.setopts(socket, packet: :line)
      {:ok, status_line} = :gen_tcp.recv(socket, 0, 5_000)

      assert "HTTP/1.1 413 " <> _reason = status_line
    end

    test "serves the session cookie with the options session_options/0 gives" do
      conn = get(build_conn(), "/people/log-in")

      assert %{"_ehos_key" => cookie} = conn.resp_cookies
      assert Map.get(cookie, :secure, false) == Endpoint.session_options()[:secure]
    end

    @tag evidence: "D-39"
    test "bounds what one message on the LiveView socket can carry, an upload's chunk included" do
      # LiveView's default chunk, which the manifest upload uses, with room for its header.
      chunk = 64_000 + 1_024

      [{"/live", Phoenix.LiveView.Socket, opts}] =
        for {"/live", _, _} = socket <- Endpoint.__sockets__(), do: socket

      frame = opts[:websocket][:max_frame_size]
      fragmented = Endpoint.config(:http)[:websocket_options][:max_fragmented_message_size]

      # D-46 says 256 KiB.
      assert is_integer(frame) and chunk <= frame and frame <= 262_144
      assert is_integer(fragmented) and chunk <= fragmented and fragmented <= 262_144
    end

    test "gives the LiveView socket the same options, read when a connection arrives" do
      for {"/live", Phoenix.LiveView.Socket, opts} <- Endpoint.__sockets__(),
          transport <- [:websocket, :longpoll] do
        assert opts[transport][:connect_info][:session] == {Endpoint, :session_options, []}
      end
    end
  end

  # The sign-in page asks whether the installation sends mail, and names it.
  defp mock_settings do
    Hammox.stub_with(Ehos.Mailer.SettingsMock, Ehos.Mailer.SettingsImpl)
    Hammox.stub_with(Ehos.Installation.SettingsMock, Ehos.Installation.SettingsImpl)
  end
end
