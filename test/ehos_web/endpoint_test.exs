defmodule EhosWeb.EndpointTest do
  # Changes the application's environment for ForceSSL, so not async.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Plug.Conn, only: [get_resp_header: 2]

  alias EhosWeb.Endpoint

  @endpoint Endpoint

  describe "session_options/1" do
    test "marks the session cookie Secure when the public address is HTTPS" do
      assert Endpoint.session_options(true)[:secure] == true
    end

    test "leaves it usable over plain HTTP in development and tests" do
      assert Endpoint.session_options(false)[:secure] == false
      assert Endpoint.session_options() == Endpoint.session_options(false)
    end

    test "keeps the cookie's name, signing and SameSite" do
      options = Endpoint.session_options(true)

      assert options[:key] == "_ehos_key"
      assert options[:store] == :cookie
      assert options[:same_site] == "Lax"
    end
  end

  describe "the endpoint" do
    test "redirects plain HTTP before anything else once TLS ends at the Ingress" do
      Application.put_env(:ehos, EhosWeb.Plugs.ForceSSL, enabled: true)
      on_exit(fn -> Application.delete_env(:ehos, EhosWeb.Plugs.ForceSSL) end)

      conn = get(build_conn(), "/people/log-in")

      assert conn.status == 301
      assert get_resp_header(conn, "location") == ["https://#{Endpoint.host()}/people/log-in"]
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
end
