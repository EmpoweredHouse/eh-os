defmodule EhosWeb.Plugs.DeprecatedAPI do
  @moduledoc """
  Marks an answer from the API's old paths, `/api/…`, as deprecated (D-91): they answer as their
  `/api/v1/…` routes through 0.5, and 0.6 removes them. The answer says so in RFC 9745's
  `deprecation` header, the date they were deprecated, and the call is logged with the path that
  replaces it and the principal that called, so whoever reads EHOS's own logs can find who still
  uses them. It runs after `EhosWeb.Plugs.APIAuth`, so only a call it accepted is marked; a refusal
  is not. No `link` header names the successor: the controllers set `link` for a page's next one,
  which would replace it.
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
      "A deprecated API path was called by #{principal(conn)}: " <>
        "#{conn.method} /api/#{path}; use /api/v1/#{path}"
    )

    Plug.Conn.put_resp_header(conn, "deprecation", @deprecated_at)
  end

  def call(conn, _opts), do: conn

  defp principal(%Plug.Conn{assigns: %{current_scope: %{workload: %{id: id}}}}),
    do: "workload #{id}"

  defp principal(%Plug.Conn{assigns: %{current_scope: %{person: %{id: id}}}}), do: "person #{id}"
  defp principal(_conn), do: "an unknown principal"
end
