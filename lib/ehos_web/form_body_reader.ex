defmodule EhosWeb.FormBodyReader do
  @moduledoc """
  `Plug.Parsers`' body reader (its `body_reader` option), which keeps, for the requests to
  `paths`, the names of the parameters their body sends, in order and as often as each is sent,
  in `conn.private[:ehos_form_names]` (#124).

  Plug keeps the last value of a repeated key, so `resource=A&resource=B` would be served for `B`,
  where RFC 6749 §3.2 sends each parameter at most once. With the names kept, the endpoint sees a
  repeat and refuses it. Only the names: the values are the client's assertion, a refresh token or
  a code, which `conn.private` must not hold for whatever prints a connection. Empty pairs (`&&`)
  are dropped, as the parser drops them.

  A form or JSON body to these routes is read up to `max_bytes`, far above what a client sends
  and far below the parsers' own limits, so a request too large is answered 413 before it is
  decoded once, let alone twice. A multipart body is not: `Plug.Parsers`' multipart parser reads
  without a body reader, to its own limit, as for any route, and these routes then refuse it or
  read no token from it. Any other request is read as `Plug.Conn.read_body/2` reads it, and
  nothing of it is kept.

      plug Plug.Parsers,
        parsers: [:urlencoded],
        body_reader: {EhosWeb.FormBodyReader, :read_body, [[["oauth", "token"]], 16_384]}
  """

  alias Plug.Conn.Utils

  @doc "Reads the body as `Plug.Conn.read_body/2` does, keeping its names for `paths`."
  @spec read_body(Plug.Conn.t(), keyword(), [[String.t()]], pos_integer()) ::
          {:ok, binary(), Plug.Conn.t()} | {:more, binary(), Plug.Conn.t()} | {:error, term()}
  def read_body(%Plug.Conn{path_info: path} = conn, opts, paths, max_bytes) do
    if path in paths do
      opts = Keyword.update(opts, :length, max_bytes, &min(&1, max_bytes))

      case Plug.Conn.read_body(conn, opts) do
        {:ok, body, conn} -> {:ok, body, kept(conn, body)}
        other -> other
      end
    else
      Plug.Conn.read_body(conn, opts)
    end
  end

  defp kept(conn, body) do
    if form?(conn),
      do: Plug.Conn.put_private(conn, :ehos_form_names, names(body)),
      else: conn
  end

  @doc """
  Whether `conn` sends a form body, `application/x-www-form-urlencoded` in any case and with any
  parameters, as `Plug.Parsers` decides it: by the first content type, if several are sent.
  """
  @spec form?(Plug.Conn.t()) :: boolean()
  def form?(conn) do
    case List.keyfind(conn.req_headers, "content-type", 0) do
      {"content-type", type} ->
        match?({:ok, "application", "x-www-form-urlencoded", _}, Utils.content_type(type))

      nil ->
        false
    end
  end

  # As Plug.Conn.Query.decode/1 reads a body: split on every `&`, an empty segment (`&&`) no
  # parameter, the name up to the first `=`, decoded. `=` and `=x` are parameters with an empty
  # name. The values are never decoded.
  defp names(body) do
    for segment <- :binary.split(body, "&", [:global]),
        segment != "",
        do: segment |> :binary.split("=") |> hd() |> URI.decode_www_form()
  end
end
