defmodule Ehos.Application do
  @moduledoc """
  Starts EHOS in the role this node was configured with (D-26): the governance plane, the operator,
  the keeper, the data gateway, the data relay, the bus proxy, the MCP server or the `ei` role, never two. The role is read in `config/runtime.exs`; see `Ehos.Role`.
  """

  use Application

  use Boundary,
    top_level?: true,
    deps: [
      Ehos,
      EhosWeb,
      Ehos.Operator,
      Ehos.Keeper,
      Ehos.Gateway,
      Ehos.Relay,
      Ehos.BusProxy,
      Ehos.Mcp,
      Ehos.Ei
    ]

  require Logger

  alias Ehos.Audit.NewerDatabaseLog
  import Cachex.Spec, only: [hook: 1]

  alias Ehos.Deployments.Poller
  alias Ehos.EnvironmentLifecycle.Expirer
  alias Ehos.Installation.Domain.Checker, as: DomainChecker
  alias Ehos.SignIn.Pruner

  # D-65, D-98, D-146, D-158, D-155, #129, D-110, D-145, D-171, D-203, D-212, D-263, D-266: the processes a governance
  # node starts beside the ones it always does, each on in a release. config/dev.exs, config/conformance.exs and
  # config/test.exs turn some off with `config :ehos, Ehos.Application, starts: [...]`, so EHOS run
  # from source does not poll or expire what the cluster's governance plane owns, and a test runs a
  # pass itself. `*_flush`: a counter writes what it counted on its own timer.
  @starts [
    poller: true,
    domain_feed: true,
    environment_expirer: true,
    build_expirer: true,
    role_binding_expirer: true,
    changes_outside: true,
    domain_checker: true,
    mapping_checker: true,
    data_sessions: true,
    pruner: true,
    trusted: true,
    licensing: true,
    refusals_flush: true,
    unrecorded_flush: true,
    alerts: true
  ]

  @typedoc "Which of the optional processes a governance node starts."
  @type starts :: %{
          poller: boolean(),
          domain_feed: boolean(),
          environment_expirer: boolean(),
          build_expirer: boolean(),
          role_binding_expirer: boolean(),
          changes_outside: boolean(),
          domain_checker: boolean(),
          mapping_checker: boolean(),
          data_sessions: boolean(),
          pruner: boolean(),
          trusted: boolean(),
          licensing: boolean(),
          refusals_flush: boolean(),
          unrecorded_flush: boolean(),
          alerts: boolean()
        }

  @typedoc """
  What `children/1` builds a node's processes from: its role; whether its endpoint serves, and so
  whether the probes' listener, the console's certificate and the four eyes' record start; the
  probes' port, and the console certificate's directory and port, where they do; this server as its
  row says it (D-263); and which optional processes start.
  """
  @type settings :: %{
          role: Ehos.Role.t(),
          server?: boolean(),
          health_port: pos_integer() | nil,
          tls: %{directory: Path.t(), port: pos_integer()} | nil,
          internal: EhosWeb.Internal.settings() | nil,
          this_server: Ehos.Alerts.server(),
          starts: starts()
        }

  @impl true
  def start(_type, _args) do
    # #2843: no argument of a function that a page's form reached when it stopped. Added first,
    # since `:logger` runs the last filter added first: the one below then writes its line, and
    # this one has no report left to walk.
    :ok = Ehos.CrashArguments.add()
    # #1640: before any page runs, so no page's form reaches the logs while an upgrade rolls out.
    :ok = NewerDatabaseLog.add()
    settings = settings()

    with {:ok, pid} <- started(settings, preflight(settings.role)),
         do: {:ok, pid, watched(settings)}
  end

  # The application's state, for `prep_stop/1`: this server, where its row is written.
  defp watched(%{role: :governance, starts: %{alerts: true}, this_server: server}), do: server
  defp watched(_settings), do: nil

  @impl true
  # D-263: first of all, before the connections drain, that this server was asked to stop. A node
  # that ends by itself does not come here.
  def prep_stop(nil), do: nil

  def prep_stop(server) do
    :ok = Ehos.Alerts.stopping(server)
    server
  end

  @doc false
  # What a start does with `preflight/2`'s answer: the node's children, or the reason it does not
  # start, said in a line of its own, not only inside the kernel's report of a failed start.
  @spec started(settings(), :ok) :: {:ok, pid()} | {:error, term()}
  @spec started(settings() | Ehos.Role.t(), {:error, String.t()}) :: {:error, String.t()}
  def started(settings, :ok) do
    configure_tls(settings)
    :ok = unchecked_images_logged(settings)
    :ok = channel_binding_logged(settings)
    settings |> children() |> Supervisor.start_link(strategy: :one_for_one, name: Ehos.Supervisor)
  end

  def started(_settings, {:error, reason}) do
    Logger.error("EHOS does not start: " <> reason)
    {:error, reason}
  end

  @doc "The settings `children/1` builds this node from, as it is configured."
  @spec settings() :: settings()
  def settings do
    server? = Phoenix.Endpoint.server?(:ehos, EhosWeb.Endpoint)
    tls = Application.get_env(:ehos, EhosWeb.TLSCertificate, [])

    %{
      role: Application.fetch_env!(:ehos, :role),
      server?: server?,
      health_port:
        if(server?, do: :ehos |> Application.fetch_env!(EhosWeb.Health) |> Keyword.fetch!(:port)),
      tls:
        if(server? and tls != [],
          do: %{directory: Keyword.fetch!(tls, :directory), port: Keyword.fetch!(tls, :port)}
        ),
      internal: if(server?, do: Application.get_env(:ehos, :internal_listener)),
      this_server: Ehos.Alerts.server(pod()),
      starts:
        :ehos |> Application.get_env(__MODULE__, []) |> Keyword.get(:starts, []) |> starts!()
    }
  end

  # Outside a cluster, the name of the host.
  defp pod,
    do: :ehos |> Application.fetch_env!(Ehos.Alerts) |> Keyword.fetch!(:pod) || hostname()

  defp hostname do
    {:ok, name} = :inet.gethostname()
    to_string(name)
  end

  @doc """
  Which optional processes start, from `given`, which may turn any of them off: every one is on
  unless `given` says otherwise, so `starts!([])` is a release's. Raises `ArgumentError` on a
  process it does not know or a value that is not a boolean.
  """
  @spec starts!(keyword()) :: starts()
  def starts!(given) do
    starts = Keyword.validate!(given, @starts)

    unless Enum.all?(starts, fn {_process, on} -> is_boolean(on) end),
      do: raise(ArgumentError, "each of Ehos.Application's starts is true or false")

    Map.new(starts)
  end

  # The modules of the native libraries the governance plane calls: passwords' hashes, mail's HTML.
  @native [Bcrypt.Base, LazyHTML.NIF]

  @doc """
  What must hold before a node in `role` starts: for the governance plane, that the longest
  credential it publishes covers the lifetime it issues (D-44), and that its issuer is HTTPS, or
  plain HTTP on a loopback host alone (#118); that the native libraries it calls load (D-224);
  and, when it ends the console's TLS itself, that its certificate reads (D-117). For the MCP
  server, that the key its replicas share reads (`Ehos.Mcp.preflight/1`); for the `ei` role, that
  its two keys read (`Ehos.Ei.preflight/1`).

  `credentials` is the credentials' configuration, `config :ehos, Ehos.Credentials`, read as the
  node starts, directly rather than through a settings behaviour: the check runs before any
  process a test could reach, and `Ehos.Credentials.SettingsImpl` (the maximum) and
  `Ehos.Console.SettingsImpl` (the issuer) read the same keys. A maximum or
  an issuer left out is refused with its reason.
  """
  @spec preflight(Ehos.Role.t(), keyword()) :: :ok | {:error, String.t()}
  def preflight(role, credentials \\ configured_credentials())

  def preflight(:governance, credentials) do
    with :ok <- Ehos.Credentials.check_lifetime(credentials[:max_lifetime]),
         :ok <- Ehos.Credentials.check_issuer(credentials[:issuer]),
         :ok <- check_native(@native),
         do: check_tls()
  end

  def preflight(:operator, _credentials), do: :ok
  def preflight(:keeper, _credentials), do: :ok
  def preflight(:gateway, _credentials), do: :ok
  def preflight(:relay, _credentials), do: :ok
  def preflight(:bus_proxy, _credentials), do: :ok
  # Its own settings, read as the node starts: the request-state key reads and is long enough.
  def preflight(:mcp, _credentials),
    do: Ehos.Mcp.preflight(Application.get_env(:ehos, Ehos.Mcp, []))

  # Its own settings, read as the node starts: the pseudonym key and the cursor key read.
  def preflight(:ei, _credentials),
    do: Ehos.Ei.preflight(Application.get_env(:ehos, Ehos.Ei, []))

  defp configured_credentials, do: Application.get_env(:ehos, Ehos.Credentials, [])

  @doc false
  # D-224: the release loads a module at its first call, so a native library that does not load
  # would fail at the first password or the first mail whose HTML is checked. The governance plane
  # loads them as it starts, and a library that does not load stops the node, as in `embedded`.
  @spec check_native([module()]) :: :ok | {:error, String.t()}
  def check_native(modules) do
    Enum.reduce_while(modules, :ok, fn module, :ok ->
      case Code.ensure_loaded(module) do
        {:module, ^module} ->
          {:cont, :ok}

        {:error, reason} ->
          {:halt,
           {:error,
            "#{inspect(module)} does not load (#{inspect(reason)}): " <>
              "its native library may not match this system"}}
      end
    end)
  end

  @doc """
  The processes a node starts, from `settings` alone (`settings/0`).

  The governance plane owns the database, the keys that sign credentials and the web endpoint.
  The operator, the keeper, the data gateway, the data relay, the bus proxy and the MCP server each start only their
  own tree, so a node in any of those roles has no connection to EHOS's database.
  """
  @spec children(settings()) :: [Supervisor.module_spec() | Supervisor.child_spec()]
  def children(%{role: :governance} = settings) do
    # D-149: the data gateway's calls, on a listener, a pool and a certificate of their own.
    # D-212: the licenses this node holds in memory, checked.
    # D-212: the calls to the license server, as one node at a time makes each.
    # D-263: before the endpoint, whose refusals it counts.
    [
      EhosWeb.Telemetry,
      Ehos.Repo,
      # D-33: read once at start; EHOS does not serve without a key to sign credentials with.
      Ehos.Credentials.Keys,
      # D-257: the key of the second factors' secrets; EHOS does not serve without one.
      Ehos.Accounts.SecondFactor.Vault,
      # D-212: the keys that may sign a license, and what the release revokes, read once at start.
      Ehos.Licensing.keys_child(),
      {Phoenix.PubSub, name: Ehos.PubSub},
      # D-80: the API's limits per principal, counted on this node.
      {Ehos.RateLimit.Counter, clean_period: :timer.minutes(1)},
      # D-117: each client's open connections to the console's TLS listener.
      {Registry, keys: :duplicate, name: EhosWeb.TLSTransport.clients()},
      # D-140: the messages past the parsers' default limit a node reads at once.
      EhosWeb.LargeBodies,
      # D-97: the live tails of the logs, counted per principal.
      {Registry, keys: :duplicate, name: Ehos.Telemetry.Followers},
      # At most so many on a node, whoever follows: each holds a connection to the store.
      {DynamicSupervisor,
       name: Ehos.Telemetry.FollowerSupervisor, strategy: :one_for_one, max_children: 200},
      # D-99: the writes of the deployments a secret's setting moved, after the decisions.
      # At most so many at once; past it, the poller writes what they would have.
      {Task.Supervisor, name: Ehos.Deployments.Rotations, max_children: 8},
      # D-163: what the log-in page asks for, after it answers (EhosWeb.LinkRequests).
      {Task.Supervisor, name: EhosWeb.LinkRequests, max_children: 32},
      # D-EI: the domain feed's renders, each bounded, and the whole descriptions read last. The
      # renders that readers start are at most 4 at once, and one for each description, so the
      # renderer's own renders always find a task.
      {Task.Supervisor, name: Ehos.DomainFeed.Tasks, max_children: 16},
      {Task.Supervisor, name: Ehos.DomainFeed.CurrentTasks, max_children: 4},
      {Registry, keys: :unique, name: Ehos.DomainFeed.Renders},
      domain_feed_cache(),
      # D-151: the mail a requested promotion sends to the people it waits for, after it commits.
      {Task.Supervisor, name: Ehos.Promotions.WaitingMail, max_children: 8},
      # D-257: the mail a requirement of a second factor sends to the people without one.
      Ehos.Accounts.second_factor_mail_child(),
      # #1033: the deployments and registrations each caller reads the parts of at once.
      EhosWeb.PartsReaders,
      # #1620, D-41: the hosts and the events each manifest version names, read once on a node.
      Ehos.Applications.VersionsKept,
      # D-110: GitHub's OIDC keys, and the exchanges refused before a trust is known, counted.
      Ehos.DeploymentIdentities.GitHubKeys,
      # D-214: the documents of the AI assistants' clients the installation lists, as this node
      # last fetched and checked them.
      Ehos.SignIn.AssistantClients,
      # #2375: the state of each environment as the console's pages show it, read once for all.
      Ehos.Environments.ShownStatusImpl,
      {Ehos.DeploymentIdentities.Refusals, flush: settings.starts.refusals_flush},
      # D-145, #1000: the refusals past the audit record's bound, counted into EHOS's own logs.
      {Ehos.Audit.Unrecorded, flush: settings.starts.unrecorded_flush}
    ] ++
      Ehos.Alerts.children(settings.this_server, settings.starts.alerts) ++
      started_if(settings.starts.trusted, Ehos.DeploymentIdentities.Trusted) ++
      Ehos.Licensing.node_children(settings.starts.licensing) ++
      tls(settings) ++
      [EhosWeb.Endpoint] ++
      health_server(settings) ++
      EhosWeb.Internal.children(Map.get(settings, :internal)) ++
      four_eyes_recorded(settings.server?) ++
      second_factor_key_logged(settings.server?) ++
      started_if(settings.starts.poller, Poller) ++
      started_if(
        settings.starts.domain_feed,
        {Ehos.DomainFeed.Renderer, backfill: &Ehos.Deployments.backfill_activations/0}
      ) ++
      started_if(settings.starts.environment_expirer, Expirer) ++
      started_if(settings.starts.build_expirer, Ehos.Builds.Expirer) ++
      started_if(settings.starts.role_binding_expirer, Ehos.RoleBindings.Expirer) ++
      started_if(settings.starts.changes_outside, Ehos.Audit.ChangesOutside) ++
      started_if(settings.starts.pruner, Pruner) ++
      started_if(settings.starts.domain_checker, DomainChecker) ++
      started_if(settings.starts.mapping_checker, Ehos.Domains.Checker) ++
      started_if(settings.starts.data_sessions, Ehos.DataAccess.Watch)
  end

  def children(%{role: :operator}), do: [Ehos.Operator]
  def children(%{role: :keeper}), do: [Ehos.Keeper]
  def children(%{role: :gateway}), do: [Ehos.Gateway]
  def children(%{role: :relay}), do: [Ehos.Relay]
  def children(%{role: :bus_proxy}), do: [Ehos.BusProxy]
  def children(%{role: :mcp}), do: [Ehos.Mcp]
  def children(%{role: :ei}), do: [Ehos.Ei]

  # D-EI: the whole descriptions `Ehos.DomainFeed.current/2` rendered last, the oldest written
  # dropped first.
  defp domain_feed_cache do
    Supervisor.child_spec(
      {Cachex,
       [
         Ehos.DomainFeed.Current,
         [hooks: [hook(module: Cachex.Limit.Evented, args: {32, []})]]
       ]},
      id: Ehos.DomainFeed.Current
    )
  end

  defp started_if(true, child), do: [child]
  defp started_if(false, _child), do: []

  # D-117: the console's certificate, when the governance plane ends its TLS, must read before the
  # listener that serves it starts.
  defp check_tls do
    case Application.get_env(:ehos, EhosWeb.TLSCertificate) do
      [_ | _] = settings -> EhosWeb.TLSCertificate.check(Keyword.fetch!(settings, :directory))
      _none -> :ok
    end
  end

  # D-117: when the governance plane ends the console's TLS, the certificate's keeper starts before
  # the endpoint, whose HTTPS listener asks it at each handshake.
  defp tls(%{tls: nil}), do: []
  defp tls(%{tls: %{directory: directory}}), do: [{EhosWeb.TLSCertificate, directory: directory}]

  # The listener's options are put in the endpoint's configuration as the node starts, rather than
  # in config/runtime.exs, since they hold a function.
  defp configure_tls(%{tls: nil}), do: :ok

  defp configure_tls(%{tls: %{directory: directory, port: port}}) do
    endpoint = Application.fetch_env!(:ehos, EhosWeb.Endpoint)

    https =
      EhosWeb.TLSCertificate.listener_options(Keyword.get(endpoint, :http, []), directory, port)

    Application.put_env(:ehos, EhosWeb.Endpoint, Keyword.put(endpoint, :https, https))
  end

  # The probes' own listener, on an internal port (see EhosWeb.Health). It listens exactly when the
  # endpoint does (PHX_SERVER, `mix phx.server`), so a node that serves nothing - `mix run`,
  # `iex -S mix`, the test suite - does not take the port from one that does.
  defp health_server(%{server?: false}), do: []
  defp health_server(%{health_port: port}), do: [{Bandit, health_server_options(port)}]

  @doc false
  # HTTP/1.1 only, as the endpoint is (config/config.exs): the kubelet's probes need no more.
  @spec health_server_options(:inet.port_number()) :: keyword()
  def health_server_options(port) do
    http_2 = get_in(Application.fetch_env!(:ehos, EhosWeb.Endpoint), [:http, :http_2_options])
    [plug: EhosWeb.Health, port: port, http_2_options: http_2 || [enabled: false]]
  end

  @doc false
  # #749: the four eyes this server enforces, recorded once as it starts when the chart changed
  # them. Only a server that serves does, as the probes' listener: not `mix run`, nor the tests.
  # Temporary: one that gives up is not restarted, and the next start records them.
  @spec four_eyes_recorded(boolean()) :: [Supervisor.child_spec() | {module(), term()}]
  def four_eyes_recorded(true), do: [{Task, &Ehos.Installation.record_four_eyes_at_start/0}]
  def four_eyes_recorded(false), do: []

  @doc false
  # #2831: a server whose key of second factors cannot read its database's secrets says so as it
  # starts, before anyone tries a code; not `mix run`, nor the tests, which serve nothing.
  @spec second_factor_key_logged(boolean()) :: [Supervisor.child_spec() | {module(), term()}]
  def second_factor_key_logged(true),
    do: [
      Supervisor.child_spec({Task, &Ehos.Accounts.log_second_factor_key/0},
        id: :second_factor_key_logged
      )
    ]

  def second_factor_key_logged(false), do: []

  # D-237: a server started without the prefixes an environment runs images from says so once, as
  # it starts; not `mix run`, nor the tests, which serve nothing.
  defp unchecked_images_logged(%{role: :governance, server?: true}),
    do: Ehos.Installation.log_unchecked_images()

  defp unchecked_images_logged(_settings), do: :ok

  # D-240: a server whose chart lowered the channel binding of its database says so once, as it
  # starts; not `mix run`, nor the tests, which serve nothing.
  defp channel_binding_logged(%{role: :governance, server?: true}),
    do: Ehos.Installation.log_database_channel_binding()

  defp channel_binding_logged(_settings), do: :ok

  # Tells Phoenix to update the endpoint configuration whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    if Application.fetch_env!(:ehos, :role) == :governance do
      EhosWeb.Endpoint.config_change(changed, removed)
    end

    :ok
  end
end
