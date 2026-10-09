defmodule EhosWeb.Plugs.OAuthRefusals do
  @moduledoc """
  Runs a plug of the endpoint that may refuse a request before the router, and answers its
  refusal at sign-in's token endpoint and userinfo in OAuth's JSON (#168).

  `Plug.Parsers` raises for a body too large (413) or one it cannot decode (400), and
  `EhosWeb.StorableText` for text EHOS cannot store (400). Raised in the endpoint, Phoenix renders
  them with `render_errors`: HTML, or `{"errors": {"detail": ...}}` to a client that accepts JSON,
  never `{"error": ..., "error_description": ...}` (RFC 6749 §5.2) nor uncached. A client library
  that expects OAuth's shape would report an unknown failure. So at those two paths, whatever the
  method (`EhosWeb.Plugs.TokenBody.path?/1`), such a refusal is answered here, as
  `invalid_request` with its status, `cache-control: no-store`, and at userinfo
  `WWW-Authenticate` (RFC 6750 §3.1). Anything else, the HTTP server's own errors reading the body
  included, is raised again, as it was.

  The answer closes the connection, as Phoenix's does once the exception reaches the server: the
  parser has read part of the body from the socket, which the connection it is answered on does
  not know, so a server keeping it open would read what is left of the body, or the next request,
  as this one's.

      plug EhosWeb.Plugs.OAuthRefusals, plug: {Plug.Parsers, parsers: [:urlencoded]}
      plug EhosWeb.Plugs.OAuthRefusals, plug: EhosWeb.StorableText
  """

  @behaviour Plug

  alias EhosWeb.Plugs.TokenBody

  @refusals [
    Plug.Parsers.RequestTooLargeError,
    Plug.Parsers.ParseError,
    Plug.Parsers.BadEncodingError,
    Plug.Conn.InvalidQueryError,
    Plug.BadRequestError
  ]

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
    refusal in @refusals ->
      if TokenBody.path?(conn.path_info),
        do: refuse(conn, refusal),
        else: reraise(refusal, __STACKTRACE__)
  end

  defp refuse(conn, refusal) do
    conn
    |> Plug.Conn.put_resp_header("cache-control", "no-store")
    |> Plug.Conn.put_resp_header("pragma", "no-cache")
    |> Plug.Conn.put_resp_header("connection", "close")
    |> challenge()
    |> Plug.Conn.put_status(Plug.Exception.status(refusal))
    |> Phoenix.Controller.json(%{
      "error" => "invalid_request",
      "error_description" => description(refusal)
    })
    |> Plug.Conn.halt()
  end

  defp challenge(conn) do
    if Enum.map(conn.path_info, &URI.decode/1) == ["oauth", "userinfo"],
      do: Plug.Conn.put_resp_header(conn, "www-authenticate", ~s(Bearer error="invalid_request")),
      else: conn
  end

  defp description(%Plug.Parsers.RequestTooLargeError{}), do: "the request body is too large"

  defp description(%Plug.BadRequestError{message: message}) do
    if message == EhosWeb.StorableText.refused(),
      do: "the request holds a NUL character, or bytes that are not UTF-8",
      else: "the request cannot be read"
  end

  defp description(_refusal), do: "the request cannot be decoded"
end
