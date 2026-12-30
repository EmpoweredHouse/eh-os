defmodule Ehos.Ei do
  @moduledoc """
  Starts the `ei` role: the API through which a recipient, such as Shugyo's EI, reads the
  catalog of the production applications that export, their views and the description of their
  business, at `https://ei.<host>/`. It has no connection to EHOS's database, no access to OpenBao,
  no signing key and none to the cluster's API: the governance plane's internal
  listener decides and records each read (`Ehos.Ei.Governance`, D-149), and the role keeps only the
  two keys every replica shares (`Ehos.Ei.Keys`).

  The tree: the pool to the governance plane, the pool to the applications, the registry of open requests (`Ehos.Ei.InFlight`),
  the rate limit's counter (`Ehos.Ei.Rate`), the probes' listener and the role's listener
  (`Ehos.Ei.Endpoint`). A request depends on no state of one replica, so any replica answers it;
  the rate limit's counts and the open requests are each replica's own. `config :ehos, Ehos.Ei`
  names:

    * `settings:` — what `Ehos.Ei.Settings.from_env/1` read from the chart's variables;
    * `settings_error:` — why those were refused, which stops the role from starting;
    * `rate:` — the rate limit's `requests:` a minute, `Ehos.Ei.Rate.defaults/0` when none;
    * `limits:` — what the work on one answer of an application may take, `Ehos.Ei.Bounded.limits/0`
      when none.
  """

  use Boundary,
    top_level?: true,
    deps: [Ehos],
    exports: [Settings, Governance, Keys, Applications]

  use Supervisor

  alias Ehos.Ei.{Bounded, InFlight, Keys, Rate, Settings}

  @in_flight Ehos.Ei.InFlight
  # Well under the listener's connections (`EhosWeb.Internal`), which the data gateway and the
  # `mcp` role share.
  @governance_connections 8
  # A connection unused for 1 second is not used again: the role opens a new one, so it never sends
  # a request on a connection the listener is closing.
  @governance_idle 1_000
  # As the `mcp` role's listener (`Ehos.Mcp`): at most 8 connections, on one acceptor, the next in
  # line kept 5 seconds, one closed after 2 seconds without a request. One recipient holds at most
  # 4 of them (`Ehos.Ei.InFlight`). The work of each on an application's answer has a bound of
  # memory (`Ehos.Ei.Bounded`). Eight at once, of the texts that cost the most, took up to 720 MiB
  # beside the role's own, and 8 answers of 4 MiB of the domain feed up to 480 MiB. This was
  # measured outside a cluster, and the chart's limit, 1 GiB, holds it with the role's own 107 MiB.
  @connections 8
  @retry_wait 100
  @retries 50
  @idle 2_000
  # Every answer of the role is at most 4 MiB.
  @max_answer 4 * 1_048_576
  # As the `mcp` role's (`Ehos.Mcp.applications_pool/1`).
  @applications_connect 15_000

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

  @doc "The largest answer the role sends, in bytes."
  @spec max_answer_bytes() :: pos_integer()
  def max_answer_bytes, do: @max_answer

  @doc """
  What must hold before the role starts, for `config`, the keyword list described above: its
  settings were read, and the two keys they name read, are at least 32 bytes each and differ,
  which `Ehos.Ei.Keys.load/2` then keeps. A start refused says why.
  """
  @spec preflight(keyword()) :: :ok | {:error, String.t()}
  def preflight(config) do
    case config[:settings] do
      %Settings{} = settings -> Keys.load(settings.pseudonym_key_file, settings.cursor_key_file)
      nil -> {:error, "cannot start the ei role: #{config[:settings_error] || "no settings"}"}
    end
  end

  @doc """
  The processes the tree starts for `config`, the keyword list described above, with the registry
  of open requests `in_flight:` where `config` names it. A node whose settings were refused does
  not start, and says why.
  """
  @spec children(keyword()) :: [Supervisor.child_spec()]
  def children(config) do
    if message = config[:settings_error], do: raise("cannot start the ei role: #{message}")

    %Settings{} = settings = Keyword.fetch!(config, :settings)
    in_flight = Keyword.get(config, :in_flight, @in_flight)

    [
      governance_pool(settings),
      applications_pool(settings),
      InFlight.child_spec(in_flight),
      {Ehos.RateLimit.Counter, clean_period: :timer.minutes(1)},
      {Bandit,
       plug: Ehos.Ei.Health, port: settings.health_port, http_2_options: [enabled: false]},
      {
        Bandit,
        # HTTP/1.1 alone, so each request takes a connection the bound counts.
        plug:
          {Ehos.Ei.Endpoint,
           settings: settings,
           rate: Keyword.get(config, :rate, Rate.defaults()),
           in_flight: in_flight,
           limits: Keyword.get(config, :limits, Bounded.limits())},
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
  The connections to the governance plane's internal listener (`Ehos.Ei.GovernanceImpl`): at most
  #{@governance_connections} from each replica, certified by the CA the settings name, and none
  used again after #{@governance_idle} ms unused. The listener also serves the data gateway and
  the `mcp` role, so a flood of tokens the role must ask EHOS about waits for these few
  connections and is refused, rather than taking the listener's.
  """
  @spec governance_pool(Settings.t()) :: Supervisor.child_spec()
  def governance_pool(%Settings{} = settings) do
    {Finch,
     name: Ehos.Ei.GovernancePool,
     pools: %{
       default: [
         size: @governance_connections,
         count: 1,
         conn_max_idle_time: @governance_idle,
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
  The connections to applications (`Ehos.Ei.ApplicationsImpl`), at their public addresses: at most
  #{@connections}, as many as the role serves requests at once, certified by the CA the settings
  name where they name one. Each call closes its connection (D-229), so the pool holds none
  between calls.
  """
  @spec applications_pool(Settings.t()) :: Supervisor.child_spec()
  def applications_pool(%Settings{} = settings) do
    {Finch,
     name: Ehos.Ei.ApplicationsPool,
     pools: %{
       default: [
         size: @connections,
         count: 1,
         conn_opts: [
           transport_opts: [timeout: @applications_connect] ++ applications_ca(settings)
         ]
       ]
     }}
    |> Supervisor.child_spec([])
  end

  defp applications_ca(%Settings{applications_ca: nil}), do: []
  defp applications_ca(%Settings{applications_ca: file}), do: [cacertfile: file]
end
