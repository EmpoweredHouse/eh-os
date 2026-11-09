defmodule EhosWeb.Plugs.ForceSSLTest do
  # When the governance plane ends the console's TLS itself, plain HTTP is only redirected, and
  # how a request arrived is the listener it came in on, never a header (D-117).
  use ExUnit.Case, async: true

  import Plug.Conn
  import Plug.Test

  alias EhosWeb.Plugs.ForceSSL

  # Plug.SSL never redirects a request to `localhost`, the endpoint's host in tests, so requests
  # here name another; the redirect goes to the endpoint's host whatever the request names.
  @request_host "ehos.example.com"

  setup {Ehos.SettingsStubs, :real}

  # As a release that ends the console's TLS itself says it, or one that does not.
  defp call(conn, enabled?) do
    mock_force_ssl(enabled?)
    ForceSSL.call(conn, ForceSSL.init([]))
  end

  describe "when the governance plane ends the console's TLS" do
    test "redirects a request that arrived over plain HTTP to the console's own host" do
      conn = conn(:get, "http://#{@request_host}/people/log-in?x=1") |> call(true)

      assert conn.halted
      assert conn.status == 301

      assert get_resp_header(conn, "location") ==
               ["https://#{EhosWeb.Endpoint.host()}/people/log-in?x=1"]
    end

    # Plug.SSL serves `localhost` over plain HTTP by default; any pod reaching the Service could
    # name it.
    test "redirects a plain-HTTP request that names localhost too" do
      conn = conn(:get, "http://localhost/people/log-in") |> call(true)

      assert conn.halted
      assert conn.status == 301
    end

    test "never redirects to the host a request names" do
      conn = conn(:get, "http://evil.example/people/log-in") |> call(true)

      assert [location] = get_resp_header(conn, "location")
      assert URI.parse(location).host == EhosWeb.Endpoint.host()
    end

    test "passes a request that came in on its HTTPS listener, with HSTS" do
      conn = conn(:get, "https://#{@request_host}/") |> call(true)

      refute conn.halted
      assert [hsts] = get_resp_header(conn, "strict-transport-security")
      assert hsts =~ "max-age="
    end

    # Nothing in front of EHOS opens the console's TLS any more, so the header is a client's word.
    test "redirects a plain-HTTP request that claims to have come over TLS" do
      conn =
        conn(:get, "http://#{@request_host}/people/log-in")
        |> put_req_header("x-forwarded-proto", "https")
        |> call(true)

      assert conn.halted
      assert conn.status == 301
      assert get_resp_header(conn, "strict-transport-security") == []
    end
  end

  describe "when TLS ends at a proxy in front, or in development and tests" do
    # Every request arrives on the plain-HTTP listener there: a redirect would loop.
    test "changes nothing" do
      conn = conn(:get, "http://localhost:4000/") |> call(false)

      refute conn.halted
      assert conn.scheme == :http
      assert get_resp_header(conn, "strict-transport-security") == []
    end
  end

  test "is off unless the release ends the console's TLS itself" do
    refute ForceSSL.enabled?()
  end

  defp mock_force_ssl(enabled?),
    do: Hammox.stub(EhosWeb.SettingsMock, :force_ssl?, fn -> enabled? end)
end
