defmodule Ehos.TailingStore do
  @moduledoc """
  A log store that tails, for the tests of `Ehos.Telemetry.Follower` (D-97): a real HTTP server
  on a free port, since a tail is a reply that does not end, which Req.Test's plug cannot give.

  It tells the test that started it of each request, as `{:tail, path, headers, form}`, and
  answers a tail with the lines it was given, one JSON object each, and a reading with
  `:query_lines`, none unless given. A tail it then holds open until the follower lets go of it
  or `:hold` milliseconds pass. With `stall: true` it begins no answer for those milliseconds.
  """

  @behaviour Plug

  import Plug.Conn

  @doc "Starts the store on a free port; it answers a tail with `lines`. Returns its URL."
  @spec start!([map()], keyword()) :: String.t()
  def start!(lines, opts \\ []) do
    options = %{
      test: self(),
      lines: lines,
      query_lines: Keyword.get(opts, :query_lines, []),
      hold: Keyword.get(opts, :hold, 10_000),
      stall: Keyword.get(opts, :stall, false)
    }

    {:ok, server} =
      ExUnit.Callbacks.start_supervised(
        {Bandit, plug: {__MODULE__, options}, port: 0, ip: :loopback, startup_log: false}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    "http://127.0.0.1:#{port}"
  end

  @impl true
  def init(options), do: options

  @impl true
  def call(conn, options) do
    {:ok, body, conn} = read_body(conn)
    send(options.test, {:tail, conn.request_path, conn.req_headers, URI.decode_query(body)})

    # A store that takes the connection and never begins its answer.
    if options.stall, do: Process.sleep(options.hold)

    conn = send_chunked(conn, 200)
    tail? = String.ends_with?(conn.request_path, "/tail")
    lines = if tail?, do: options.lines, else: options.query_lines
    body = Enum.map_join(lines, "", &(Jason.encode!(&1) <> "\n"))

    # Only a tail is held open; a reading ends with its lines.
    case chunk(conn, body) do
      {:ok, conn} ->
        if tail?, do: hold(conn, options.hold), else: conn

      {:error, _closed} ->
        conn
    end
  end

  # Nothing more comes; an empty chunk would end a chunked reply, so the store sends an empty line
  # now and then, which tells it whether the follower is still there.
  defp hold(conn, left) when left <= 0, do: conn

  defp hold(conn, left) do
    Process.sleep(50)

    case chunk(conn, "\n") do
      {:ok, conn} -> hold(conn, left - 50)
      {:error, _closed} -> conn
    end
  end
end
