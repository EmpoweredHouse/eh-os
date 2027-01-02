defmodule EhosWeb.Plugs.LoopbackCORS do
  @moduledoc """
  Answers cross-origin requests from a page served on the person's computer, at a loopback
  address, for the few endpoints such a page calls (D-214): the MCP Inspector's page, at
  `http://127.0.0.1:6274`, calls the token, metadata and revocation endpoints from the browser.

  `CORSPlug` sends the headers, and answers a preflight request, only for an origin `http` on
  `127.0.0.1` or `[::1]`, with a port or not, and never allows credentials, so no cookie of the
  console goes with such a request. The router mounts it on those endpoints alone; the
  authorization endpoint and every page that reads a cookie stay closed to other origins.
  """

  @behaviour Plug

  @loopback ~r"\Ahttp://(127\.0\.0\.1|\[::1\])(:[1-9][0-9]{0,4})?\z"

  @impl true
  def init(_opts) do
    CORSPlug.init(
      origin: &__MODULE__.origin/1,
      credentials: false,
      methods: ["GET", "POST"],
      headers: ["*"],
      # A browser hides it from the page otherwise, and a 429 says there how long to wait.
      expose: ["Retry-After"],
      max_age: 600
    )
  end

  @impl true
  def call(conn, opts), do: CORSPlug.call(conn, opts)

  @doc """
  The origin of `conn`'s request when it is a loopback one, the only origin this plug allows, or
  `[]`, which allows none.

      iex> conn = Plug.Test.conn(:post, "/oauth/token") |> Plug.Conn.put_req_header("origin", "http://127.0.0.1:6274")
      iex> EhosWeb.Plugs.LoopbackCORS.origin(conn)
      "http://127.0.0.1:6274"
      iex> conn = Plug.Test.conn(:post, "/oauth/token") |> Plug.Conn.put_req_header("origin", "http://localhost:6274")
      iex> EhosWeb.Plugs.LoopbackCORS.origin(conn)
      []
  """
  @spec origin(Plug.Conn.t()) :: String.t() | []
  def origin(conn) do
    case Plug.Conn.get_req_header(conn, "origin") do
      [origin] -> if Regex.match?(@loopback, origin), do: origin, else: []
      _none -> []
    end
  end
end
