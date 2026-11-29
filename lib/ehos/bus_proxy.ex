defmodule Ehos.BusProxy do
  @moduledoc """
  Starts the bus proxy role (D-206): for one application in one environment, it holds the
  application's NATS user and serves its adapter over HTTP, publishing only the names and fields
  approved there and fetching only from the application's own durable consumers (D-210). It holds
  no service account token and reaches nothing but NATS.

  The tree is the polls' registry, the NATS connection and the HTTP listener. Its start options,
  or `config :ehos, Ehos.BusProxy` where they say nothing, name:

    * `settings:` — what `Ehos.BusProxy.Settings.from_env/1` read;
    * `settings_error:` — why those were refused, which stops the proxy from starting;
    * `connection:`, `polls:` — the names the connection and the registry are registered under,
      `Ehos.BusProxy.Connection` and `Ehos.BusProxy.Polls` by default;
    * `body_ms:` — how long a request's body may take to arrive, 30 000 by default.
  """

  use Boundary,
    top_level?: true,
    deps: [],
    exports: [Settings, Config, Nats, NatsImpl, Proxy, Router, Publish, Consume]

  use Supervisor

  alias Ehos.BusProxy.{Config, Nats, Proxy, Router, Settings}

  # How many publishes are served at once. Each may hold a body of about 26 MiB while it is
  # checked: decoding the worst one the bounds admit (13 million numbers in one list) took 2
  # seconds and left about 360 MB live, so the proxy's memory is sized for one.
  @max_publishing 1

  @doc "Starts the bus proxy's supervision tree."
  @spec start_link(keyword()) :: Supervisor.on_start()
  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    opts
    |> config()
    |> children()
    |> Supervisor.init(strategy: :one_for_one)
  end

  defp config(opts) do
    given = Keyword.take(opts, [:settings, :settings_error, :connection, :polls, :body_ms])

    :ehos
    |> Application.get_env(__MODULE__, [])
    |> configured(given)
    |> Keyword.merge(given)
  end

  # Settings given replace the configuration's, and why it refused its own.
  defp configured(config, given) do
    if Keyword.has_key?(given, :settings),
      do: Keyword.delete(config, :settings_error),
      else: config
  end

  @doc """
  The processes the tree starts for `config`, the keyword list described above. A node whose
  settings were refused does not start, and says why.
  """
  @spec children(keyword()) :: [Supervisor.child_spec() | {module(), term()}]
  def children(config) do
    if message = config[:settings_error], do: raise("cannot start the bus proxy: #{message}")

    %Settings{} = settings = Keyword.fetch!(config, :settings)
    connection = Keyword.get(config, :connection, Ehos.BusProxy.Connection)
    polls = Keyword.get(config, :polls, Ehos.BusProxy.Polls)

    proxy = %Proxy{
      config: settings.config,
      inbox_prefix: Config.inbox_prefix(settings.config),
      connection: connection,
      polls: polls,
      publishing: :atomics.new(1, signed: true),
      max_publishing: @max_publishing,
      body_ms: Keyword.get(config, :body_ms, 30_000)
    }

    [
      {Registry, keys: :unique, name: polls},
      %{
        id: :nats,
        start: {Nats.current(), :start_link, [connection_options(settings.config, connection)]}
      },
      {Bandit,
       plug: {Router, proxy},
       port: settings.port,
       ip: {0, 0, 0, 0, 0, 0, 0, 0},
       http_2_options: [enabled: false]}
    ]
  end

  @doc """
  The options of the proxy's connection to NATS, registered as `connection`: TLS checked against
  the configuration's CA and the server's name, the user's JWT and its seed, given as a function
  so that no process state or report shows it, replies on the user's own inbox, and a word at once
  when nothing answers a request.
  """
  @spec connection_options(Config.t(), atom()) :: map()
  def connection_options(%Config{} = config, connection) do
    %{
      name: connection,
      backoff_period: 2_000,
      connection_settings: [
        %{
          host: config.host,
          port: config.port,
          tls: true,
          ssl_opts: [
            verify: :verify_peer,
            cacerts: [config.ca],
            server_name_indication: String.to_charlist(config.host),
            customize_hostname_check: [
              match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
            ],
            versions: [:"tlsv1.3", :"tlsv1.2"]
          ],
          jwt: config.jwt,
          nkey_seed: config.seed,
          name: "ehos-bus-proxy-#{config.application}-#{config.environment}",
          inbox_prefix: Config.inbox_prefix(config),
          no_responders: true,
          connection_timeout: 5_000
        }
      ]
    }
  end
end
