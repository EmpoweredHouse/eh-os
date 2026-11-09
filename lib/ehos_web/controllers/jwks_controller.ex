defmodule EhosWeb.JWKSController do
  @moduledoc """
  Serves `GET /.well-known/jwks.json`, the public half of every key EHOS signs credentials with, current
  and previous, as a JSON Web Key Set (D-33). Applications verify credentials against it while
  EHOS is down, from the copy they keep (D-34).
  """

  use EhosWeb, :controller

  alias Ehos.Credentials

  @doc "`GET /.well-known/jwks.json`: the public keys EHOS signs credentials with."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, _params) do
    conn
    # After a rotation a verifier that meets an unknown kid fetches again (D-34); a cache between
    # them must not answer with the set from before.
    |> put_resp_header("cache-control", "no-cache")
    |> json(Credentials.jwks())
  end
end
