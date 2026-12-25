defmodule EhosWeb.LiveConnection do
  @moduledoc """
  Opens a connection to the console's live socket as a browser does, with its cookies and the CSRF
  token of the page it is on, over a WebSocket or over long-poll. `conn` is a request that was
  answered, such as `get(conn, ~p"/")`, whose browser opens it.
  """

  use Boundary, top_level?: true, check: [out: false]

  import Phoenix.ConnTest

  @endpoint EhosWeb.Endpoint

  @doc "What `/live/longpoll` answers to a new session: its `status`, and its `token` if it is kept."
  @spec long_poll(Plug.Conn.t(), map()) :: map()
  def long_poll(conn, params \\ %{}) do
    conn
    |> recycle()
    |> get("/live/longpoll", query(conn, params))
    |> json_response(200)
  end

  @doc """
  The status line's code that the server at `port` answers a WebSocket's request with, and the
  connection, which stays open after 101.
  """
  @spec web_socket(Plug.Conn.t(), :inet.port_number(), map()) :: {String.t(), :gen_tcp.socket()}
  def web_socket(conn, port, params \\ %{}) do
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])

    cookies = conn |> recycle() |> Plug.Conn.get_req_header("cookie") |> Enum.join("; ")

    :ok =
      :gen_tcp.send(socket, [
        "GET /live/websocket?#{URI.encode_query(query(conn, params))} HTTP/1.1\r\n",
        "host: localhost\r\nconnection: Upgrade\r\nupgrade: websocket\r\n",
        "sec-websocket-version: 13\r\nsec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\n",
        "cookie: #{cookies}\r\n\r\n"
      ])

    {:ok, "HTTP/1.1 " <> <<status::binary-size(3)>> <> _rest} = :gen_tcp.recv(socket, 0, 5_000)
    {status, socket}
  end

  @doc "Sends a heartbeat over an open WebSocket, and waits for its answer."
  @spec heartbeat(:gen_tcp.socket()) :: :ok
  def heartbeat(socket) do
    message = ~s([null,"1","phoenix","heartbeat",{}])
    # One text frame from a client, whose mask of zeros leaves the text as it is.
    :ok = :gen_tcp.send(socket, [<<0x81, 1::1, byte_size(message)::7, 0::32>>, message])
    {:ok, <<0x81, _length, _reply::binary>>} = :gen_tcp.recv(socket, 0, 5_000)
    :ok
  end

  @doc "A server of the console on a port of its own, for `web_socket/3`."
  @spec server_options() :: keyword()
  def server_options,
    do: [plug: @endpoint] ++ Keyword.merge(@endpoint.config(:http), port: 0, startup_log: false)

  defp query(conn, params),
    do: Map.merge(%{"vsn" => "2.0.0", "_csrf_token" => csrf(conn)}, params)

  defp csrf(%{resp_body: body}) when is_binary(body) and body != "" do
    body
    |> LazyHTML.from_document()
    |> LazyHTML.query("meta[name='csrf-token']")
    |> LazyHTML.attribute("content")
    |> List.first("")
  end

  defp csrf(_conn), do: ""
end
