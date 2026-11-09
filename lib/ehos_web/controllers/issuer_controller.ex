defmodule EhosWeb.IssuerController do
  @moduledoc """
  Serves `GET /.well-known/ehos-issuer`, the issuer document (D-44). It names the issuer, where its keys
  are, the format of its credentials and the longest one it issues, so that an application bounds
  a credential's lifetime by what EHOS says rather than by a constant of its own. An application
  fetches it with the keys, on the same schedule.
  """

  use EhosWeb, :controller

  alias Ehos.Credentials

  @doc "`GET /.well-known/ehos-issuer`: the issuer of EHOS's credentials."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, _params) do
    conn
    # Fetched with the JWKS, so cached as the JWKS is: never answered from before a change.
    |> put_resp_header("cache-control", "no-cache")
    |> json(Credentials.issuer_document())
  end
end
