defmodule EhosWeb.Plugs.TokenBody do
  @moduledoc """
  `Plug.Parsers`' body reader, which keeps the token endpoint's form body, the revocation
  endpoint's (D-89) and userinfo's, as it was sent, in `conn.private[:ehos_token_body]`, beside
  what the parser decodes from it (#124).

  `Plug.Parsers` keeps the last value of a repeated key, so `resource=A&resource=B` would be read
  as B alone, where RFC 6749 §3.2 says a parameter is sent at most once. The token endpoint reads
  the body's own pairs, as the authorization endpoint reads its query's, and refuses a repeat
  (`EhosWeb.SignInController`); userinfo refuses an `access_token` sent twice. Every other request
  is read as `Plug.Conn.read_body/2` reads it.

  The token endpoint's body, the revocation endpoint's and userinfo's, is read up to 64 KiB by the
  parsers that read through this reader, the form's and JSON's, whatever their own limits: a token
  request is a few kilobytes, its client assertion the largest part, and its pairs are decoded a
  second time before anyone is authenticated. A longer one is refused by the parser, as one past
  the parser's own limit is, and answered 413 in OAuth's JSON (`EhosWeb.Plugs.OAuthRefusals`). The
  multipart parser reads its parts itself, under its own limit, and the token endpoint refuses
  what it parses, as userinfo reads no token from it.

      plug Plug.Parsers, ..., body_reader: {EhosWeb.Plugs.TokenBody, :read_body, []}
  """

  @paths [["oauth", "token"], ["oauth", "revoke"], ["oauth", "userinfo"]]
  @max_bytes 64 * 1024

  @doc """
  Reads the body as `Plug.Conn.read_body/2` does, keeping the token, revocation and userinfo
  endpoints' bodies.
  """
  @spec read_body(Plug.Conn.t(), keyword()) ::
          {:ok, binary(), Plug.Conn.t()} | {:more, binary(), Plug.Conn.t()} | {:error, term()}
  def read_body(%Plug.Conn{method: "POST", path_info: path} = conn, opts) do
    if path?(path), do: read_token_body(conn, opts), else: Plug.Conn.read_body(conn, opts)
  end

  def read_body(conn, opts), do: Plug.Conn.read_body(conn, opts)

  defp read_token_body(conn, opts) do
    opts = Keyword.update(opts, :length, @max_bytes, &min(&1, @max_bytes))

    case Plug.Conn.read_body(conn, opts) do
      {status, chunk, conn} when status in [:ok, :more] -> {status, chunk, kept(conn, chunk)}
      error -> error
    end
  end

  @doc """
  Whether `path_info` is the token endpoint's, the revocation endpoint's or userinfo's, decoded as
  the router decodes it: so `/oauth/%74oken`, which the router serves as the token endpoint, is
  one. A malformed escape is no route's path.
  """
  @spec path?([String.t()]) :: boolean()
  def path?(path) do
    Enum.map(path, &URI.decode/1) in @paths
  rescue
    ArgumentError -> false
  end

  @doc "The most of the token, revocation or userinfo endpoint's body that is read."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  # A body read in more than one chunk is kept whole.
  defp kept(conn, chunk) do
    body =
      case conn.private do
        %{ehos_token_body: kept} -> kept <> chunk
        _first -> chunk
      end

    Plug.Conn.put_private(conn, :ehos_token_body, body)
  end
end
