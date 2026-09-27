defmodule EhosWeb.Plugs.ForceSSLTest do
  # The console's public address decides whether plain HTTP is served at all (D-45's review).
  use ExUnit.Case, async: true

  import Plug.Conn
  import Plug.Test

  alias EhosWeb.Plugs.ForceSSL

  defp call(conn, https?), do: ForceSSL.call(conn, ForceSSL.init(https?: fn -> https? end))

  describe "when the public address is HTTPS" do
    test "redirects a request that arrived over plain HTTP, and serves nothing else" do
      conn = conn(:get, "http://ehos.localhost/people/log-in?x=1") |> call(true)

      assert conn.halted
      assert conn.status == 301
      assert get_resp_header(conn, "location") == ["https://ehos.localhost/people/log-in?x=1"]
    end

    test "passes a request the Ingress received over TLS, with HSTS" do
      conn =
        conn(:get, "http://ehos.localhost/")
        |> put_req_header("x-forwarded-proto", "https")
        |> call(true)

      refute conn.halted
      assert conn.scheme == :https
      assert [hsts] = get_resp_header(conn, "strict-transport-security")
      assert hsts =~ "max-age="
    end
  end

  describe "when the public address is HTTP, as in development and tests" do
    test "changes nothing" do
      conn = conn(:get, "http://localhost:4000/") |> call(false)

      refute conn.halted
      assert conn.scheme == :http
      assert get_resp_header(conn, "strict-transport-security") == []
    end
  end

  test "the endpoint's public address is HTTP in tests, so the suite is served as before" do
    refute EhosWeb.Endpoint.https?()
  end
end
