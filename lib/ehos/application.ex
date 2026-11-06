defmodule Ehos.Application do
  @moduledoc """
  Starts EHOS in the role this node was configured with (D-26): the governance plane or the
  operator, never both. The role is read in `config/runtime.exs`; see `Ehos.Role`.
  """

  use Application
  use Boundary, top_level?: true, deps: [Ehos, EhosWeb, Ehos.Operator]

  require Logger

  alias Ehos.Deployments.Poller
  alias Ehos.Environments.Expirer
  alias Ehos.Installation.Domain.Checker, as: DomainChecker
  alias Ehos.SignIn.Pruner

  @impl true
  def start(_type, _args) do
    role = Application.fetch_env!(:ehos, :role)
    started(role, preflight(role))
  end

  @doc false
  # What a start does with `preflight/2`'s answer: the node's children, or the reason it does not
  # start, said in a line of its own, not only inside the kernel's report of a failed start.
  @spec started(Ehos.Role.t(), :ok | {:error, String.t()}) :: Supervisor.on_start()
  def started(role, :ok),
    do: role |> children() |> Supervisor.start_link(strategy: :one_for_one, name: Ehos.Supervisor)

  def started(_role, {:error, reason}) do
    Logger.error("EHOS does not start: " <> reason)
    {:error, reason}
  end

  @doc """
  What must hold before a node in `role` starts: for the governance plane, that the longest
  credential it publishes covers the lifetime it issues (D-44), and that its issuer is HTTPS, or
  plain HTTP on a loopback host alone (#118); and, when it ends the console's TLS itself, that its
  certificate reads (D-117).

  `credentials` is the credentials' configuration, `config :ehos, Ehos.Credentials`, read as the
  node starts, directly rather than through `Ehos.Credentials.Settings`: the check runs before any
  process a test could reach, and `Ehos.Credentials.SettingsImpl` reads the same key. A maximum or
  an issuer left out is refused with its reason.
  """
  @spec preflight(Ehos.Role.t(), keyword()) :: :ok | {:error, String.t()}
  def preflight(role, credentials \\ configured_credentials())

  def preflight(:governance, credentials) do
    with :ok <- Ehos.Credentials.check_lifetime(credentials[:max_lifetime]),
         :ok <- Ehos.Credentials.check_issuer(credentials[:issuer]),
         do: check_tls()
  end

  def preflight(:operator, _credentials), do: :ok

  defp configured_credentials, do: Application.get_env(:ehos, Ehos.Credentials, [])

  @doc """
  The processes a node starts in `role`.

  The governance plane owns the database, the keys that sign credentials and the web endpoint.
  The operator starts only its own tree, so a node in that role has no database connection and
  listens on no port.
  """
  @spec children(Ehos.Role.t()) :: [Supervisor.module_spec()]
  def children(:governance) do
    [
      EhosWeb.Telemetry,
      Ehos.Repo,
      # D-33: read once at start; EHOS does not serve without a key to sign credentials with.
      Ehos.Credentials.Keys,
      {Phoenix.PubSub, name: Ehos.PubSub},
      # D-80: the API's limits per principal, counted on this node.
      {Ehos.RateLimit.Counter, clean_period: :timer.minutes(1)},
      # D-117: each client's open connections to the console's TLS listener.
      {Registry, keys: :duplicate, name: EhosWeb.TLSTransport.clients()},
      # D-97: the live tails of the logs, counted per principal.
      {Registry, keys: :duplicate, name: Ehos.Telemetry.Followers},
      # At most so many on a node, whoever follows: each holds a connection to the store.
      {DynamicSupervisor,
       name: Ehos.Telemetry.FollowerSupervisor, strategy: :one_for_one, max_children: 200},
      # D-99: the writes of the deployments a secret's setting moved, after the decisions.
      # At most so many at once; past it, the poller writes what they would have.
      {Task.Supervisor, name: Ehos.Deployments.Rotations, max_children: 8},
      # D-163: what the log-in page asks for, a sign-in link or a reset, after it answers, so that
      # the time of the answer does not say whether the address is someone's. At most so many at
      # once; past it, the request is dropped, and the page answers the same.
      {Task.Supervisor, name: EhosWeb.LinkRequests, max_children: 32},
      # D-151: the mail a requested promotion sends to the people it waits for, after it commits.
      {Task.Supervisor, name: Ehos.Promotions.WaitingMail, max_children: 8},
      # #1033: the deployments and registrations each caller reads the parts of at once.
      EhosWeb.PartsReaders,
      # D-110: GitHub's OIDC keys, and the exchanges refused before a trust is known, counted.
      Ehos.DeploymentIdentities.GitHubKeys,
      Ehos.DeploymentIdentities.Refusals,
      # D-145, #1000: the refusals past the audit record's bound, counted into EHOS's own logs.
      Ehos.Audit.Unrecorded
    ] ++
      trusted() ++
      tls() ++
      [EhosWeb.Endpoint] ++
      health_server() ++
      four_eyes_recorded(Phoenix.Endpoint.server?(:ehos, EhosWeb.Endpoint)) ++
      poller() ++ expirer() ++ build_expirer() ++ pruner() ++ domain_checker()
  end

  def children(:operator), do: [Ehos.Operator]

  # D-117: the console's certificate, when the governance plane ends its TLS, must read before the
  # listener that serves it starts.
  defp check_tls do
    case Application.get_env(:ehos, EhosWeb.TLSCertificate) do
      [_ | _] = settings -> EhosWeb.TLSCertificate.check(Keyword.fetch!(settings, :directory))
      _none -> :ok
    end
  end

  # D-117: when the governance plane ends the console's TLS, the certificate's keeper starts before
  # the endpoint, whose HTTPS listener asks it at each handshake. The listener's options are put in
  # the endpoint's configuration here rather than in config/runtime.exs, since they hold a function.
  defp tls do
    with true <- Phoenix.Endpoint.server?(:ehos, EhosWeb.Endpoint),
         [_ | _] = settings <- Application.get_env(:ehos, EhosWeb.TLSCertificate, []) do
      directory = Keyword.fetch!(settings, :directory)
      endpoint = Application.fetch_env!(:ehos, EhosWeb.Endpoint)

      https =
        EhosWeb.TLSCertificate.listener_options(
          Keyword.get(endpoint, :http, []),
          directory,
          Keyword.fetch!(settings, :port)
        )

      Application.put_env(:ehos, EhosWeb.Endpoint, Keyword.put(endpoint, :https, https))
      [{EhosWeb.TLSCertificate, directory: directory}]
    else
      _ -> []
    end
  end

  # The probes' own listener, on an internal port (see EhosWeb.Health). It listens exactly when the
  # endpoint does (PHX_SERVER, `mix phx.server`), so a node that serves nothing - `mix run`,
  # `iex -S mix`, the test suite - does not take the port from one that does.
  defp health_server do
    if Phoenix.Endpoint.server?(:ehos, EhosWeb.Endpoint) do
      port = :ehos |> Application.fetch_env!(EhosWeb.Health) |> Keyword.fetch!(:port)
      [{Bandit, health_server_options(port)}]
    else
      []
    end
  end

  @doc false
  # HTTP/1.1 only, as the endpoint is (config/config.exs): the kubelet's probes need no more.
  def health_server_options(port) do
    http_2 = get_in(Application.fetch_env!(:ehos, EhosWeb.Endpoint), [:http, :http_2_options])
    [plug: EhosWeb.Health, port: port, http_2_options: http_2 || [enabled: false]]
  end

  @doc false
  # #749: the four eyes this server enforces, recorded once as it starts when the chart changed
  # them. Only a server that serves does, as the probes' listener: not `mix run`, nor the tests.
  # Temporary: one that gives up is not restarted, and the next start records them.
  def four_eyes_recorded(true), do: [{Task, &Ehos.Installation.record_four_eyes_at_start/0}]
  def four_eyes_recorded(false), do: []

  # D-65: one on each governance node, unless configured off, as tests and development are.
  defp poller do
    if Poller.enabled?(), do: [Poller], else: []
  end

  # D-98, D-100: one on each governance node, unless configured off, as tests and development are.
  defp expirer do
    if Expirer.enabled?(), do: [Expirer], else: []
  end

  # D-146: one on each governance node, unless configured off, as tests and development are.
  defp build_expirer do
    if Ehos.Builds.Expirer.enabled?(), do: [Ehos.Builds.Expirer], else: []
  end

  # D-158, D-162: one on each governance node, unless configured off, as tests and development are.
  defp domain_checker do
    if DomainChecker.enabled?(), do: [DomainChecker], else: []
  end

  # #129: one on each governance node, unless configured off, as tests are.
  defp pruner do
    if Pruner.enabled?(), do: [Pruner], else: []
  end

  # D-110: the trusted repositories in memory, read before the endpoint takes a request; the tests,
  # whose rows are each test's own, ask the database instead. Trusted.enabled?/0 says the same, but
  # is not the boundary's to export.
  defp trusted do
    config = Application.get_env(:ehos, Ehos.DeploymentIdentities.Trusted, [])

    if Keyword.get(config, :enabled, true),
      do: [Ehos.DeploymentIdentities.Trusted],
      else: []
  end

  # Tells Phoenix to update the endpoint configuration whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    if Application.fetch_env!(:ehos, :role) == :governance do
      EhosWeb.Endpoint.config_change(changed, removed)
    end

    :ok
  end
end
