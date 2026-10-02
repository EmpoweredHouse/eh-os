defmodule EhosWeb.Plugs.TokenBody do
  @moduledoc """
  `Plug.Parsers`' body reader, which keeps the token endpoint's form body as it was sent in
  `conn.private[:ehos_token_body]`, beside what the parser decodes from it (#124).

  `Plug.Parsers` keeps the last value of a repeated key, so `resource=A&resource=B` would be read
  as B alone, where RFC 6749 §3.2 says a parameter is sent at most once. The token endpoint reads
  the body's own pairs, as the authorization endpoint reads its query's, and refuses a repeat
  (`EhosWeb.SignInController`). Every other request is read as `Plug.Conn.read_body/2` reads it.

      plug Plug.Parsers, ..., body_reader: {EhosWeb.Plugs.TokenBody, :read_body, []}
  """

  @path ["oauth", "token"]

  @doc "Reads the body as `Plug.Conn.read_body/2` does, keeping the token endpoint's."
  @spec read_body(Plug.Conn.t(), keyword()) ::
          {:ok, binary(), Plug.Conn.t()} | {:more, binary(), Plug.Conn.t()} | {:error, term()}
  def read_body(%Plug.Conn{method: "POST", path_info: @path} = conn, opts) do
    case Plug.Conn.read_body(conn, opts) do
      {status, chunk, conn} when status in [:ok, :more] -> {status, chunk, kept(conn, chunk)}
      error -> error
    end
  end

  def read_body(conn, opts), do: Plug.Conn.read_body(conn, opts)

  # A body read in more than one chunk is kept whole.
  defp kept(conn, chunk),
    do:
      Plug.Conn.put_private(
        conn,
        :ehos_token_body,
        (conn.private[:ehos_token_body] || "") <> chunk
      )
end
