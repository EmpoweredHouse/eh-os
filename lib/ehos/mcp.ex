defmodule Ehos.Mcp do
  @moduledoc """
  Starts the `mcp` role (D-214, D-215): the MCP server through which a person reaches the
  company's applications from an AI assistant, signed in as themselves, one environment at an
  address of its own. It has no connection to EHOS's database, no access to OpenBao, no signing
  key and none to the cluster's API: it learns each person's view and credentials from the
  governance plane's internal listener (`Ehos.Mcp.Governance`), and calls the applications at
  their own addresses.

  The tree: the two caches (`Ehos.Mcp.Access`), the rate limit's counter (`Ehos.Mcp.Rate`), the
  count of each person's checks of arguments (`Ehos.Mcp.Checks`), the probes' listener and the
  MCP listener (`Ehos.Mcp.Endpoint`). A request depends on no state of one replica, so any replica
  answers it: a confirmation's state comes back with the client, and the rate limit's counts and
  the count of checks are each replica's own. `config :ehos, Ehos.Mcp` names:

    * `settings:` — what `Ehos.Mcp.Settings.from_env/1` read from the chart's variables;
    * `settings_error:` — why those were refused, which stops the role from starting;
    * `rate:` — the rate limit's `calls:` and `commands:` a minute, `Ehos.Mcp.Rate.defaults/0`
      when none.
  """

  use Boundary,
    top_level?: true,
    deps: [Ehos],
    exports: [Settings, Governance, Applications]

  use Supervisor

  import Cachex.Spec, only: [hook: 1]

  alias Ehos.Mcp.{Checks, InFlight, Rate, RequestStateKey, Settings}

  @views Ehos.Mcp.Views
  @credentials Ehos.Mcp.Credentials
  @in_flight Ehos.Mcp.InFlight
  @checks Ehos.Mcp.Checks
  # Well under the listener's connections (`EhosWeb.Internal`), which the data gateway shares.
  @governance_connections 8
  # The MCP listener holds at most 8 connections, on one acceptor, since ThousandIsland counts its
  # bound per acceptor and would refuse on a full one while another has room. Connections past it
  # wait in line, accepted one at a time as a slot frees, checked every 100 milliseconds; the first
  # in line is closed after 5 seconds without one. A connection is closed after 2 seconds without
  # a request, or between two pieces of its headers. Traefik reads a body whole before it sends it
  # on, and drops a connection after 1 second unused, so it never sends a request on one the pod is
  # closing (the chart's `mcp.yaml`). So a slot whose request ends within 3 seconds of a
  # connection's arrival in line still takes it, and the pooled connections of one proxy cannot
  # hold the slots from another. One person holds at most 4 of the 8 (`Ehos.Mcp.InFlight`).
  # A request holds three pieces of JSON, each at most 256 KiB and decoded: its body
  # (`Ehos.Mcp.Endpoint`), the person's view (`Ehos.SignIn.AssistantExchange.max_view_bytes/0`)
  # and the application's answer (`Ehos.Mcp.ApplicationsImpl`). JSON of tiny objects decodes to
  # about 11 times its size, and a request reads the person's view twice, so 8 such requests,
  # served for real with `mix ehos.mcp.memory`, take up to about 140 MiB beside the role's caches:
  # about 420 MiB in all on a node with 32 CPUs, and 488 MiB with the page cache (#2292).
  @connections 8
  # D-229: every pod reaches the ingress controller as one address, which it holds to 64
  # connections. Each application's pool is closed once unused for this long, so a pod holds about
  # the 8 connections its 8 requests use, rather than every connection it ever opened.
  @applications_idle 5_000
  @retry_wait 100
  @retries 50
  @idle 2_000

  @doc "Starts the role's supervision tree."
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
  What must hold before the role starts, for `config`, the keyword list described above: its
  settings were read, and the request-state key they name reads and is at least 64 bytes, which
  `Ehos.Mcp.RequestStateKey.load/1` then keeps. A start refused says why.
  """
  @spec preflight(keyword()) :: :ok | {:error, String.t()}
  def preflight(config) do
    case config[:settings] do
      %Settings{request_state_key_file: file} -> RequestStateKey.load(file)
      nil -> {:error, "cannot start the mcp role: #{config[:settings_error] || "no settings"}"}
    end
  end

  @doc """
  The processes the tree starts for `config`, the keyword list described above, with the caches
  named `views:` and `credentials:`, and the registry of checks `checks:`, where `config` names
  them. A node whose settings were refused does not start, and says why.
  """
  @spec children(keyword()) :: [Supervisor.child_spec()]
  def children(config) do
    if message = config[:settings_error], do: raise("cannot start the mcp role: #{message}")

    %Settings{} = settings = Keyword.fetch!(config, :settings)
    views = Keyword.get(config, :views, @views)
    credentials = Keyword.get(config, :credentials, @credentials)
    in_flight = Keyword.get(config, :in_flight, @in_flight)
    checks = Keyword.get(config, :checks, @checks)

    [
      cache(views, settings.max_views),
      cache(credentials, settings.max_credentials),
      governance_pool(settings),
      applications_pool(settings),
      InFlight.child_spec(in_flight),
      {Ehos.RateLimit.Counter, clean_period: :timer.minutes(1)},
      Checks.child_spec(checks),
      {Bandit,
       plug: Ehos.Mcp.Health, port: settings.health_port, http_2_options: [enabled: false]},
      {
        Bandit,
        # HTTP/1.1 alone, so each request takes a connection the bound counts.
        plug:
          {Ehos.Mcp.Endpoint,
           settings: settings,
           views: views,
           credentials: credentials,
           checks: checks,
           rate: Keyword.get(config, :rate, Rate.defaults()),
           in_flight: in_flight},
        ip: {0, 0, 0, 0, 0, 0, 0, 0},
        port: settings.port,
        http_2_options: [enabled: false],
        thousand_island_options: [
          num_acceptors: 1,
          num_connections: @connections,
          max_connections_retry_wait: @retry_wait,
          max_connections_retry_count: @retries,
          read_timeout: @idle
        ]
      }
    ]
  end

  @doc """
  The connections to the governance plane's internal listener (`Ehos.Mcp.GovernanceImpl`): at most
  #{@governance_connections} from each replica, certified by the CA the settings name. The listener
  also serves the data gateway, so a flood of tokens the role must ask EHOS about waits for these
  few connections and is refused, rather than taking the listener's.
  """
  @spec governance_pool(Settings.t()) :: Supervisor.child_spec()
  def governance_pool(%Settings{} = settings) do
    {Finch,
     name: Ehos.Mcp.GovernancePool,
     pools: %{
       default: [
         size: @governance_connections,
         count: 1,
         conn_opts: [
           transport_opts: [
             cacertfile: settings.governance_ca,
             versions: [:"tlsv1.3"],
             timeout: 10_000
           ]
         ]
       ]
     }}
    |> Supervisor.child_spec([])
  end

  @doc """
  The connections to applications (`Ehos.Mcp.ApplicationsImpl`), at their public addresses: a pool
  for each application, of at most #{@connections} connections, as many as the role serves requests
  at once, certified by the CA the settings name where they name one. A pool unused for `idle`
  milliseconds (#{@applications_idle} by default) is closed with its connections (D-229).
  """
  @spec applications_pool(Settings.t(), pos_integer()) :: Supervisor.child_spec()
  def applications_pool(%Settings{} = settings, idle \\ @applications_idle) do
    transport = if ca = settings.applications_ca, do: [cacertfile: ca], else: []

    {Finch,
     name: Ehos.Mcp.ApplicationsPool,
     pools: %{
       default: [
         size: @connections,
         count: 1,
         pool_max_idle_time: idle,
         conn_opts: [transport_opts: [timeout: 15_000] ++ transport]
       ]
     }}
    |> Supervisor.child_spec(id: Ehos.Mcp.ApplicationsPool)
  end

  @doc """
  The key every replica shares to encrypt what a call carries over to the next one (phantom_mcp's
  `Phantom.RequestState`), from `Ehos.Mcp.RequestStateKey`.
  """
  @spec request_state_key() :: binary()
  def request_state_key, do: RequestStateKey.current().read()

  # At most `limit` entries, the oldest written dropped first, each also dropped at its end.
  defp cache(name, limit) do
    Supervisor.child_spec(
      {Cachex, [name, [hooks: [hook(module: Cachex.Limit.Evented, args: {limit, []})]]]},
      id: name
    )
  end
end
