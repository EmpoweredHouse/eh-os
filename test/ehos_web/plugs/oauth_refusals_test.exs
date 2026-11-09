defmodule EhosWeb.Plugs.OAuthRefusalsTest do
  # #168: a refusal before the router, in OAuth's JSON at the token, revocation and userinfo
  # endpoints only.
  use ExUnit.Case, async: true

  import Plug.Test

  alias EhosWeb.Plugs.OAuthRefusals
  alias Plug.Parsers.ParseError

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

    assert Jason.decode!(conn.resp_body) == %{
             "error" => "invalid_request",
             "error_description" => "the request body is too large"
           }

    assert Plug.Conn.get_resp_header(conn, "www-authenticate") == []
    # What is left of the body is never read as the next request.
    assert Plug.Conn.get_resp_header(conn, "connection") == ["close"]
  end

  test "does not close an HTTP/2 connection, which frames each stream and forbids the header" do
    conn =
      "/oauth/token"
      |> too_large()
      |> put_http_protocol(:"HTTP/2")
      |> OAuthRefusals.call(@parsers)

    assert conn.status == 413
    assert Plug.Conn.get_resp_header(conn, "connection") == []
  end

  # Over a real HTTP/1.1 connection: the body's rest, and a request sent after it, are not read.
  test "answers on a real connection and closes it, reading nothing more" do
    server =
      start_supervised!(
        {Bandit,
         plug: {OAuthRefusals, plug: {Plug.Parsers, parsers: [:urlencoded], length: 1_000}},
         port: 0,
         ip: :loopback,
         startup_log: false}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    {:ok, socket} = :gen_tcp.connect(~c"localhost", port, [:binary, active: false])
    body = String.duplicate("a", 200_000)

    request =
      "POST /oauth/token HTTP/1.1\r\nhost: localhost\r\n" <>
        "content-type: application/x-www-form-urlencoded\r\n" <>
        "content-length: #{byte_size(body)}\r\n\r\n" <>
        body <> "GET /next HTTP/1.1\r\nhost: localhost\r\n\r\n"

    # The server may close before the whole request is written.
    _sent = :gen_tcp.send(socket, request)
    {response, :closed} = receive_all(socket, "")

    assert ["HTTP/1.1 413 " <> _status | _rest] = String.split(response, "\r\n")
    assert response =~ "connection: close"
    assert length(Regex.scan(~r"HTTP/1\.\d \d{3} ", response)) == 1
  end

  defp receive_all(socket, received) do
    case :gen_tcp.recv(socket, 0, 5_000) do
      {:ok, data} -> receive_all(socket, received <> data)
      {:error, reason} -> {received, reason}
    end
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
          Bandit.HTTPError.exception(message: "Body read timeout", plug_status: :request_timeout),
          # As the multipart parser wraps what it did not raise itself.
          ParseError.exception(exception: Bandit.TransportError.exception([]))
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
