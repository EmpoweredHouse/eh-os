defmodule EhosWeb.FormBodyReader do
  @moduledoc """
  `Plug.Parsers`' body reader (its `body_reader` option), which keeps the token endpoint's form
  body as it was sent, in `conn.private[:ehos_form_body]`, beside the parameters the parser
  decodes from it (#124).

  Plug keeps the last value of a repeated key, so `resource=A&resource=B` would be served for `B`,
  where RFC 6749 §3.2 sends each parameter at most once. With the body kept, the token endpoint
  sees every pair and refuses a repeat. Any other request is read as `Plug.Conn.read_body/2`
  reads it, and nothing of it is kept.
  """

  @kept [["oauth", "token"]]

  @doc "Reads the body as `Plug.Conn.read_body/2` does, keeping it for the token endpoint."
  @spec read_body(Plug.Conn.t(), keyword()) ::
          {:ok, binary(), Plug.Conn.t()} | {:more, binary(), Plug.Conn.t()} | {:error, term()}
  def read_body(%Plug.Conn{path_info: path} = conn, opts) when path in @kept do
    case Plug.Conn.read_body(conn, opts) do
      {:ok, body, conn} -> {:ok, body, keep(conn, body)}
      {:more, body, conn} -> {:more, body, keep(conn, body)}
      error -> error
    end
  end

  def read_body(conn, opts), do: Plug.Conn.read_body(conn, opts)

  # The parser may read the body in parts; they are kept in order.
  defp keep(conn, part),
    do:
      Plug.Conn.put_private(conn, :ehos_form_body, (conn.private[:ehos_form_body] || "") <> part)
end
