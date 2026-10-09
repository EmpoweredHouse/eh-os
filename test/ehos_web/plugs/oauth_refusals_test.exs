defmodule EhosWeb.Plugs.OAuthRefusalsTest do
  # #168: a refusal before the router, in OAuth's JSON at the token endpoint and userinfo only.
  use ExUnit.Case, async: true

  import Plug.Test

  alias EhosWeb.Plugs.OAuthRefusals

  @parsers OAuthRefusals.init(
             plug:
               {Plug.Parsers,
                parsers: [:urlencoded],
                length: 1_000,
                body_reader: {EhosWeb.Plugs.TokenBody, :read_body, []}}
           )

  defp too_large(path) do
    :post
    |> conn(path, String.duplicate("a", 1_001))
    |> Plug.Conn.put_req_header("content-type", "application/x-www-form-urlencoded")
  end

  test "answers the token endpoint's refusal as invalid_request, with the parser's status" do
    conn = "/oauth/token" |> too_large() |> OAuthRefusals.call(@parsers)

    assert conn.halted
    assert conn.status == 413
    assert %{"error" => "invalid_request"} = Jason.decode!(conn.resp_body)
    assert Plug.Conn.get_resp_header(conn, "www-authenticate") == []
    # What is left of the body is never read as the next request.
    assert Plug.Conn.get_resp_header(conn, "connection") == ["close"]
  end

  test "raises every other path's refusal again, for Phoenix to render" do
    for path <- ["/people/log-in", "/api/people", "/oauth/authorize"] do
      assert_raise Plug.Parsers.RequestTooLargeError, fn ->
        path |> too_large() |> OAuthRefusals.call(@parsers)
      end
    end
  end

  @doc false
  def fail(_conn, _opts, exception), do: raise(exception)

  test "raises again what is not a refusal, the server's own errors reading the body included" do
    for exception <- [
          RuntimeError.exception("not a refusal"),
          Bandit.HTTPError.exception(message: "Body read timeout", plug_status: :request_timeout)
        ] do
      opts =
        OAuthRefusals.init(
          plug:
            {Plug.Parsers, parsers: [:urlencoded], body_reader: {__MODULE__, :fail, [exception]}}
        )

      assert_raise exception.__struct__, fn ->
        "/oauth/token" |> too_large() |> OAuthRefusals.call(opts)
      end
    end
  end

  test "passes on what the plug lets through" do
    opts = OAuthRefusals.init(plug: EhosWeb.StorableText)
    conn = conn(:get, "/oauth/userinfo?a=b") |> Plug.Conn.fetch_query_params()

    assert OAuthRefusals.call(conn, opts) == conn
  end
end
