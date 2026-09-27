defmodule EhosWeb.Plugs.ForceSSL do
  @moduledoc """
  Serves the console over HTTPS only when its public address is HTTPS: a request that arrived
  over plain HTTP is redirected, and a response over HTTPS carries HSTS so the browser does not
  try plain HTTP again.

  TLS ends at the Ingress, which says how a request arrived in `x-forwarded-proto`. Whether the
  public address is HTTPS is asked when a request arrives, because the release sets it at start
  (`PHX_URL_SCHEME`); in development and tests it is HTTP, and this plug changes nothing.

  Options: `:https?`, a function of no arguments answering whether the public address is HTTPS.
  Defaults to `EhosWeb.Endpoint.https?/0`.
  """

  @behaviour Plug

  @impl Plug
  def init(opts) do
    %{
      ssl: Plug.SSL.init(rewrite_on: [:x_forwarded_proto], hsts: true, host: nil),
      https?: Keyword.get(opts, :https?, &EhosWeb.Endpoint.https?/0)
    }
  end

  @impl Plug
  def call(conn, %{ssl: ssl, https?: https?}) do
    if https?.(), do: Plug.SSL.call(conn, ssl), else: conn
  end
end
