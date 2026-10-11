defmodule EhosWeb.Plugs.DeprecatedAPI do
  @moduledoc """
  Marks an answer from the API's old paths, `/api/…`, as deprecated (D-91): they answer as their
  `/api/v1/…` routes through 0.5, and 0.6 removes them. The answer says so in RFC 9745's
  `deprecation` header, the date they were deprecated, and the call is logged with the path that
  replaces it, so an operator can find who still uses them. No `link` header names the successor:
  a page's answer already uses `link` for its next page.
  """

  @behaviour Plug

  require Logger

  # 11 October 2026, when /api/v1 was introduced, as an RFC 9745 date: `@` and Unix seconds.
  @deprecated_at "@1791676800"

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(%Plug.Conn{path_info: ["api", "v1" | _]} = conn, _opts), do: conn

  def call(%Plug.Conn{path_info: ["api" | rest]} = conn, _opts) do
    path = Enum.join(rest, "/")

    Logger.info(
      "A deprecated API path was called: #{conn.method} /api/#{path}; use /api/v1/#{path}"
    )

    Plug.Conn.put_resp_header(conn, "deprecation", @deprecated_at)
  end

  def call(conn, _opts), do: conn
end
