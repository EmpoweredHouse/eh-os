defmodule EhosWeb.Plugs.OAuthRefusals do
  @moduledoc """
  Runs a plug of the endpoint that may refuse a request before the router, and answers its
  refusal at sign-in's token endpoint and userinfo in OAuth's JSON (#168).

  `Plug.Parsers` raises for a body too large (413) or one it cannot decode (400), and
  `EhosWeb.StorableText` for text EHOS cannot store (400). Raised in the endpoint, Phoenix renders
  them with `render_errors`: HTML, or `{"errors": {"detail": ...}}` to a client that accepts JSON,
  never `{"error": ..., "error_description": ...}` (RFC 6749 §5.2) nor uncached. A client library
  that expects OAuth's shape would report an unknown failure. So at those two paths
  (`EhosWeb.Plugs.TokenBody.path?/1`), a refusal with a 4xx status is answered here, as
  `invalid_request` with that status, `cache-control: no-store`, and at userinfo
  `WWW-Authenticate` (RFC 6750 §3.1). Anything else is raised again, as it was.

      plug EhosWeb.Plugs.OAuthRefusals, plug: {Plug.Parsers, parsers: [:urlencoded]}
      plug EhosWeb.Plugs.OAuthRefusals, plug: EhosWeb.StorableText
  """

  @behaviour Plug

  alias EhosWeb.Plugs.TokenBody

  @impl true
  def init(opts) do
    {plug, plug_opts} =
      case Keyword.fetch!(opts, :plug) do
        {plug, plug_opts} -> {plug, plug_opts}
        plug -> {plug, []}
      end

    {plug, plug.init(plug_opts)}
  end

  @impl true
  def call(conn, {plug, opts}) do
    plug.call(conn, opts)
  rescue
    exception ->
      status = Plug.Exception.status(exception)

      if status in 400..499 and TokenBody.path?(conn.path_info),
        do: refuse(conn, status),
        else: reraise(exception, __STACKTRACE__)
  end

  defp refuse(conn, status) do
    conn
    |> Plug.Conn.put_resp_header("cache-control", "no-store")
    |> Plug.Conn.put_resp_header("pragma", "no-cache")
    |> challenge()
    |> Plug.Conn.put_status(status)
    |> Phoenix.Controller.json(%{
      "error" => "invalid_request",
      "error_description" => description(status)
    })
    |> Plug.Conn.halt()
  end

  defp challenge(conn) do
    if conn.path_info |> List.last() |> URI.decode() == "userinfo",
      do: Plug.Conn.put_resp_header(conn, "www-authenticate", ~s(Bearer error="invalid_request")),
      else: conn
  end

  defp description(413), do: "the request body is too large"
  defp description(_status), do: "the request cannot be read"
end
