defmodule EhosWeb.Plugs.ForceSSL do
  @moduledoc """
  Serves the console over HTTPS only, when TLS ends at EHOS's own Ingress: a request that arrived
  over plain HTTP is redirected to the console's host, and a response over HTTPS carries HSTS so
  the browser does not try plain HTTP again.

  The Ingress says how a request arrived in `x-forwarded-proto`. That is the truth only when TLS
  ends at the Ingress. When it ends at a proxy in front, the Ingress sees plain HTTP and says so,
  and redirecting would loop; that proxy redirects instead. So it is on only when the release is
  told so (`PHX_FORCE_SSL`, which the chart sets with `governance.ingress.tls.secretName`, D-45),
  and off in development and tests.

  Options: `:enabled?`, a function of no arguments answering whether it is on. Defaults to
  `enabled?/0`.
  """

  @behaviour Plug

  @impl Plug
  def init(opts) do
    %{
      # The console's own host, never the request's, so a redirect cannot be pointed elsewhere.
      ssl:
        Plug.SSL.init(
          rewrite_on: [:x_forwarded_proto],
          hsts: true,
          host: {EhosWeb.Endpoint, :host, []}
        ),
      enabled?: Keyword.get(opts, :enabled?, &__MODULE__.enabled?/0)
    }
  end

  @impl Plug
  def call(conn, %{ssl: ssl, enabled?: enabled?}) do
    if enabled?.(), do: Plug.SSL.call(conn, ssl), else: conn
  end

  @doc "Whether the release was told that TLS ends at its Ingress (`config :ehos, #{inspect(__MODULE__)}, enabled: true`)."
  @spec enabled?() :: boolean()
  def enabled?, do: Application.get_env(:ehos, __MODULE__, [])[:enabled] == true
end
