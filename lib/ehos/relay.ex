defmodule Ehos.Relay do
  @moduledoc """
  Starts the data relay role (D-194): in `ehos-data`, it carries the data gateway's connections to
  the instances, so that an instance's `pg_hba` can admit a session's role from the relay's pods
  alone. It holds no token, no key and no password, and ends no TLS: what passes it is the
  client's TLS with the instance.

  The tree is the probes' listener (`Ehos.Relay.Health`) and the connections' listener
  (`Ehos.Relay.Handler`). Its start options, or `config :ehos, Ehos.Relay` where they say
  nothing, name:

    * `settings:` — what `Ehos.Relay.Settings.from_env/1` read from the chart's variables;
    * `settings_error:` — why those were refused, which stops the relay from starting.
  """

  use Boundary,
    top_level?: true,
    deps: [],
    exports: [Settings, Handler, Health, Admission, Instance]

  use Supervisor

  alias Ehos.Relay.{Handler, Health, Settings}

  @doc "Starts the relay's supervision tree."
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
    case Keyword.take(opts, [:settings, :settings_error]) do
      [] -> Application.get_env(:ehos, __MODULE__, [])
      given -> given
    end
  end

  @doc """
  The processes the tree starts for `config`, the keyword list described above. A node whose
  settings were refused does not start, and says why.
  """
  @spec children(keyword()) :: [{module(), keyword()}]
  def children(config) do
    if message = config[:settings_error], do: raise("cannot start the data relay: #{message}")

    %Settings{} = settings = Keyword.fetch!(config, :settings)

    [
      {Bandit,
       plug: {Health, settings: settings},
       port: settings.health_port,
       http_2_options: [enabled: false]},
      {ThousandIsland, listener_options(settings)}
    ]
  end

  @doc """
  The listener's options for `settings`: plain TCP, since the bytes are already TLS, and no read
  timeout once a connection is through, since a session's connection may wait for hours between
  statements; the gateway closes it at the session's end (D-149).
  """
  @spec listener_options(Settings.t()) :: keyword()
  def listener_options(%Settings{} = settings) do
    [
      port: settings.port,
      handler_module: Handler,
      handler_options: settings,
      # One acceptor, so the bound is the relay's, not one per acceptor.
      num_acceptors: 1,
      num_connections: settings.max_connections,
      read_timeout: :infinity,
      # Keepalive finds a gateway gone without a word, after the node's keepalive time (two hours
      # by Linux's default), so a longer session's connection and its backend do not stay to its end.
      transport_options: [ip: {0, 0, 0, 0, 0, 0, 0, 0}, nodelay: true, keepalive: true]
    ]
  end
end
