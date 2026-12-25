defmodule EhosWeb.NamedPartsTest do
  # D-259: whether a request names a part, over a real connection: the adapter of the other tests
  # holds the whole body, and has no connection to leave in the wrong state.
  use ExUnit.Case, async: true

  @moduletag evidence: "D-259"

  defmodule Named do
    @moduledoc false
    @behaviour Plug

    @parsers Plug.Parsers.init(
               parsers: [:urlencoded, :multipart, :json],
               pass: ["*/*"],
               json_decoder: Jason
             )

    @impl Plug
    def init(options), do: options

    @impl Plug
    def call(conn, _options) do
      conn = Plug.Parsers.call(conn, @parsers)
      {named, conn} = EhosWeb.NamedParts.given(conn, conn.params)

      # The method shows whether the request was read from its first byte.
      Plug.Conn.send_resp(conn, 200, Jason.encode!(%{conn.method => named}))
    end
  end

  setup do
    server = start_supervised!({Bandit, plug: Named, ip: :loopback, port: 0, startup_log: false})
    {:ok, {_address, port}} = ThousandIsland.listener_info(server)
    {:ok, socket} = :gen_tcp.connect(~c"localhost", port, [:binary, :inet, active: false])
    %{socket: socket}
  end

  @part ~s({"list":"application"})

  test "a body no parser read is named, and leaves the connection right for the next request",
       %{socket: socket} do
    for headers <- ["content-type: text/plain\r\n", ""] do
      # The body comes after the headers, so the server reads it from the connection.
      send_headers(socket, headers <> "content-length: #{byte_size(@part)}\r\n")
      Process.sleep(50)
      :ok = :gen_tcp.send(socket, @part)
      assert answer(socket) == %{"POST" => %{"body" => "unread"}}
    end

    send_headers(socket, "")
    assert answer(socket) == %{"POST" => %{}}
  end

  test "a part a parser read is named as it was sent, and no body or an empty one names none",
       %{socket: socket} do
    json = "content-type: application/json\r\n"

    for {body, named} <- [{@part, %{"list" => "application"}}, {"{}", %{}}, {"", %{}}] do
      send_headers(socket, json <> "content-length: #{byte_size(body)}\r\n")
      :ok = :gen_tcp.send(socket, body)
      assert answer(socket) == %{"POST" => named}
    end
  end

  # The parser drops a part with no name, so it read the body and names nothing.
  test "a form whose part has no name is named", %{socket: socket} do
    body = "--x\r\ncontent-type: application/json\r\n\r\n#{@part}\r\n--x--\r\n"
    form = "content-type: multipart/mixed; boundary=x\r\n"

    send_headers(socket, form <> "content-length: #{byte_size(body)}\r\n")
    :ok = :gen_tcp.send(socket, body)
    assert answer(socket) == %{"POST" => %{"body" => "unread"}}
  end

  defp send_headers(socket, headers),
    do: :ok = :gen_tcp.send(socket, "POST / HTTP/1.1\r\nhost: localhost\r\n#{headers}\r\n")

  # One answer, whose body is as long as its content-length says.
  defp answer(socket, read \\ "") do
    with [head, body] <- String.split(read, "\r\n\r\n", parts: 2),
         [_, length] <- Regex.run(~r/content-length: (\d+)/, head),
         true <- byte_size(body) == String.to_integer(length) do
      assert head =~ "HTTP/1.1 200"
      Jason.decode!(body)
    else
      _incomplete ->
        {:ok, more} = :gen_tcp.recv(socket, 0, 2_000)
        answer(socket, read <> more)
    end
  end
end
