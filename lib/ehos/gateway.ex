defmodule Ehos.Gateway do
  @moduledoc """
  Starts the data gateway role (D-149): it carries a person's database session from their client
  to the session's instance, one WebSocket per connection at `data.<host>` (D-179), and holds
  nothing that opens the data, no connection to EHOS's database, no access to OpenBao and none to
  the cluster's API. It learns each tunnel's instance from the governance plane's internal
  listener, and checks its tunnels there every fifteen seconds.

  The tree: the registry of client connections the TLS listener counts (`EhosWeb.TLSTransport`),
  the registry of tunnels, the gateway's certificate's keeper, the check, the probes' listener and
  the tunnels' listener. `config :ehos, Ehos.Gateway` names:

    * `settings:` — what `Ehos.Gateway.Settings.from_env/1` read from the chart's variables;
    * `settings_error:` — why those were refused, which stops the gateway from starting.
  """

  use Boundary,
    top_level?: true,
    deps: [Ehos, EhosWeb],
    exports: [Settings, Governance]

  use Supervisor

  alias Ehos.Gateway.{Checker, Settings, Tunnels}

  @certificate Ehos.Gateway.Certificate

  @doc "Starts the gateway's supervision tree."
  @spec start_link(keyword()) :: Supervisor.on_start()
  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ehos
    |> Application.get_env(__MODULE__, [])
    |> children()
    |> Supervisor.init(strategy: :one_for_one)
  end

  @doc """
  The processes the tree starts for `config`, the keyword list described above. A node whose
  settings were refused does not start, and says why.
  """
  @spec children(keyword()) :: [Supervisor.child_spec() | {module(), term()} | module()]
  def children(config) do
    if message = config[:settings_error], do: raise("cannot start the data gateway: #{message}")

    %Settings{} = settings = Keyword.fetch!(config, :settings)

    [
      {Registry, keys: :duplicate, name: EhosWeb.TLSTransport.clients()},
      # D-149: each source address's requests, counted on this node.
      {Ehos.RateLimit.Counter, clean_period: :timer.minutes(1)},
      Tunnels,
      {EhosWeb.TLSCertificate, directory: settings.certificate, name: @certificate},
      {Checker, settings: settings},
      {Bandit,
       plug: Ehos.Gateway.Health, port: settings.health_port, http_2_options: [enabled: false]},
      {Bandit, listener_options(settings)}
    ]
  end

  @doc """
  The tunnels' listener: TLS 1.3 alone, ended by the gateway with its own certificate, after the
  PROXY header the ingress controller sends (`EhosWeb.TLSTransport`), asking every client for a
  certificate and refusing a handshake without one (D-179). `opts` takes `transport:`, the
  listener's transport, `EhosWeb.TLSTransport` unless given; `certificate:`, the name of the
  certificate's keeper; and `router:`, the router's options beside the settings.
  """
  @spec listener_options(Settings.t(), keyword()) :: keyword()
  def listener_options(settings, opts \\ []) do
    certificate = Keyword.get(opts, :certificate, @certificate)

    [
      plug: {Ehos.Gateway.Router, [settings: settings] ++ Keyword.get(opts, :router, [])},
      scheme: :https,
      ip: {0, 0, 0, 0, 0, 0, 0, 0},
      port: settings.port,
      http_2_options: [enabled: false],
      # One request a connection: a tunnel is one, and a refused client opens another connection,
      # which the transport counts against its address.
      http_1_options: [max_requests: 1],
      thousand_island_options: [
        transport_module: Keyword.get(opts, :transport, EhosWeb.TLSTransport),
        # A bound per acceptor: the listener holds at most the tunnels and 50 more connections.
        num_acceptors: 1,
        num_connections: settings.max_tunnels + 50,
        transport_options:
          settings.certificate
          |> EhosWeb.TLSCertificate.ssl_options(certificate)
          # Renegotiation is TLS 1.2's, which this listener does not speak.
          |> Keyword.delete(:client_renegotiation)
          |> Kernel.++(client_certificate())
      ]
    ]
  end

  @doc """
  The TLS options that ask a client for its certificate and take one signed by its own key: the
  handshake proves the client holds the key, and the key alone is what the governance plane
  checks (D-179, `EhosTunnel.Certificate.gateway_ssl_options/0`). TLS 1.3 alone.
  """
  @spec client_certificate() :: keyword()
  def client_certificate,
    do: [versions: [:"tlsv1.3"]] ++ EhosTunnel.Certificate.gateway_ssl_options()
end
