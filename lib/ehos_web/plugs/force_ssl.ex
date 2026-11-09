defmodule EhosWeb.Plugs.ForceSSL do
  @moduledoc """
  Serves the console over HTTPS only, when the governance plane ends its TLS itself (D-117): a
  request that arrived on the plain-HTTP listener is redirected to the console's host, and a
  response on the HTTPS listener carries HSTS so the browser does not try plain HTTP again.

  How a request arrived is the listener it came in on, never a header: the ingress controller
  passes the console's TLS through unopened, so nothing in front of EHOS can say, and a client
  could say anything. When TLS ends at a proxy in front instead, every request arrives on the
  plain-HTTP listener and a redirect would loop; that proxy redirects. So it is on only when the
  release ends TLS itself (`EHOS_TLS_DIR`, which the chart sets with
  `governance.ingress.tls.secretName`), and off in development and tests, as
  `c:EhosWeb.Settings.force_ssl?/0` says at each request. It takes no options.
  """

  @behaviour Plug

  @impl Plug
  def init([]) do
    %{
      # The console's own host, never the request's, so a redirect cannot be pointed elsewhere.
      # `exclude: []`: Plug.SSL would otherwise serve `localhost` over plain HTTP, which any pod
      # reaching the governance plane's Service could name.
      ssl: Plug.SSL.init(hsts: true, exclude: [], host: {EhosWeb.Endpoint, :host, []})
    }
  end

  @impl Plug
  def call(conn, %{ssl: ssl}) do
    if enabled?(), do: Plug.SSL.call(conn, ssl), else: conn
  end

  @doc "Whether the release ends the console's TLS itself, as `EhosWeb.Settings` says."
  @spec enabled?() :: boolean()
  def enabled?, do: EhosWeb.Settings.current().force_ssl?()
end
