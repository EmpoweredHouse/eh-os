defmodule EhosWeb.Plugs.ForceSSLTest do
  # When TLS ends at EHOS's own Ingress, plain HTTP is only redirected (D-45's review).
  use ExUnit.Case, async: true

  import Plug.Conn
  import Plug.Test

  alias EhosWeb.Plugs.ForceSSL

  # Plug.SSL never redirects a request to `localhost`, the endpoint's host in tests, so requests
  # here name another; the redirect goes to the endpoint's host whatever the request names.
  @request_host "ehos.example.com"

  defp call(conn, enabled?), do: ForceSSL.call(conn, ForceSSL.init(enabled?: fn -> enabled? end))

  describe "when TLS ends at the Ingress" do
    test "redirects a request that arrived over plain HTTP to the console's own host" do
      conn = conn(:get, "http://#{@request_host}/people/log-in?x=1") |> call(true)

      assert conn.halted
      assert conn.status == 301

      assert get_resp_header(conn, "location") ==
               ["https://#{EhosWeb.Endpoint.host()}/people/log-in?x=1"]
    end

    test "never redirects to the host a request names" do
      conn = conn(:get, "http://evil.example/people/log-in") |> call(true)

      assert [location] = get_resp_header(conn, "location")
      assert URI.parse(location).host == EhosWeb.Endpoint.host()
    end

    test "passes a request the Ingress received over TLS, with HSTS" do
      conn =
        conn(:get, "http://#{@request_host}/")
        |> put_req_header("x-forwarded-proto", "https")
        |> call(true)

      refute conn.halted
      assert conn.scheme == :https
      assert [hsts] = get_resp_header(conn, "strict-transport-security")
      assert hsts =~ "max-age="
    end
  end

  describe "when TLS ends in front of the Ingress, or in development and tests" do
    # The Ingress sees plain HTTP there and says so: a redirect would loop.
    test "changes nothing" do
      conn = conn(:get, "http://localhost:4000/") |> call(false)

      refute conn.halted
      assert conn.scheme == :http
      assert get_resp_header(conn, "strict-transport-security") == []
    end
  end

  test "is off unless the release says TLS ends at its Ingress" do
    refute ForceSSL.enabled?()
  end
end
