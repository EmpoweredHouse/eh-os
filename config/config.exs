# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :ehos, :scopes,
  person: [
    default: true,
    module: Ehos.Accounts.Scope,
    assign_key: :current_scope,
    access_path: [:person, :id],
    schema_key: :person_id,
    schema_type: :binary_id,
    schema_table: :people,
    test_data_fixture: Ehos.AccountsFixtures,
    test_setup_helper: :register_and_log_in_person
  ]

config :ehos,
  ecto_repos: [Ehos.Repo],
  generators: [timestamp_type: :utc_datetime, binary_id: true]

# Migrations take a PostgreSQL advisory lock rather than locking the migrations table, so replicas
# starting together wait for each other instead of racing (D-30).
config :ehos, Ehos.Repo,
  migration_lock: :pg_advisory_lock,
  # Migration output is logged through the same JSON formatter as everything else.
  start_apps_before_migration: [:logger_json]

# bonny names the operator's leader-election lease after the operator and places it in this
# namespace; in the cluster, BONNY_POD_NAMESPACE (from the pod) takes precedence. The operator's
# Role covers only ehos-system, so the lease must be there, not in bonny's default namespace.
config :bonny, operator_name: "ehos-operator", namespace: "ehos-system"

# The internal listener for the cluster's probes (EhosWeb.Health). It runs whenever the endpoint
# does.
config :ehos, EhosWeb.Health, port: 4001

# D-160: the implementation of each behaviour, read at compile time. config/test.exs names the
# mocks; config/runtime.exs never writes an `impl:`, so a release's boot check never sees one
# change.
config :ehos, Ehos.Health, impl: Ehos.HealthImpl
config :ehos, Ehos.SignIn.Clients, impl: Ehos.SignIn.ClientsImpl
config :ehos, Ehos.Installation.Cluster, impl: Ehos.Installation.ClusterImpl
# The governance plane reaches no Kubernetes API unless config/dev.exs or config/runtime.exs names
# its connection.
config :ehos, Ehos.Environments.Cluster, impl: Ehos.Environments.ClusterImpl, conn: nil
config :ehos, Ehos.Resources.Cluster, impl: Ehos.Resources.ClusterImpl
config :ehos, Ehos.Deployments.Cluster, impl: Ehos.Deployments.ClusterImpl
config :ehos, Ehos.DataAccess.Cluster, impl: Ehos.DataAccess.ClusterImpl
config :ehos, Ehos.Operator.Kube, impl: Ehos.Operator.KubeImpl
config :ehos, Ehos.Operator.CollectorMetrics, impl: Ehos.Operator.CollectorMetricsImpl
config :ehos, Ehos.Operator.Nats.Connector, impl: Ehos.Operator.Nats.ConnectorImpl
config :ehos, Ehos.BusProxy.Nats, impl: Ehos.BusProxy.NatsImpl
config :ehos, Ehos.Cluster.Client, impl: Ehos.Cluster.ClientImpl
config :ehos, Ehos.Operator.JobEnvironment, impl: Ehos.Operator.JobEnvironmentImpl
config :ehos, Ehos.Clock, impl: Ehos.ClockImpl
# D-54: no data resource unless config/dev.exs or the chart (config/runtime.exs) names one.
config :ehos, Ehos.Resources, entries: []

# D-99: no OpenBao unless config/runtime.exs names it.
config :ehos, Ehos.Cluster.SecretStore, impl: Ehos.Cluster.SecretStoreImpl, openbao: nil
config :ehos, Ehos.Cluster.SecretStoreSettings, impl: Ehos.Cluster.SecretStoreSettingsImpl
config :ehos, Ehos.DeploymentIdentities.GitHubJWKS, impl: Ehos.DeploymentIdentities.GitHubJWKSImpl
config :ehos, Ehos.EgressProxy.Request, impl: Ehos.EgressProxy.RequestImpl
config :ehos, Ehos.DeploymentIdentities.GitHub, impl: Ehos.DeploymentIdentities.GitHubImpl
config :ehos, Ehos.DeploymentIdentities.GitHubApp, impl: Ehos.DeploymentIdentities.GitHubAppImpl
config :ehos, Ehos.Licensing.Server, impl: Ehos.Licensing.ServerImpl
config :ehos, Ehos.Licensing.Client, impl: Ehos.Licensing.ClientImpl
config :ehos, Ehos.DNS, impl: Ehos.DNSImpl
config :ehos, Ehos.RateLimit, impl: Ehos.RateLimitImpl
config :ehos, Ehos.Environments.ShownStatus, impl: Ehos.Environments.ShownStatusImpl
config :ehos, Ehos.Telemetry.Store, impl: Ehos.Telemetry.StoreImpl
config :ehos, Ehos.Mailer.Settings, impl: Ehos.Mailer.SettingsImpl
config :ehos, Ehos.Mailer.Delivery, impl: Ehos.Mailer.DeliveryImpl
config :ehos, Ehos.Environments.Settings, impl: Ehos.Environments.SettingsImpl
config :ehos, Ehos.SignIn.Settings, impl: Ehos.SignIn.SettingsImpl
# D-EI: the ei role's address, which config/runtime.exs reads in every environment.
config :ehos, Ehos.EiRecipients.Settings, impl: Ehos.EiRecipients.SettingsImpl
config :ehos, Ehos.SignIn.ClientDocument, impl: Ehos.SignIn.ClientDocumentImpl
config :ehos, Ehos.Installation.Settings, impl: Ehos.Installation.SettingsImpl
config :ehos, Ehos.Licensing.Release, impl: Ehos.Licensing.ReleaseImpl
config :ehos, Ehos.Console.Settings, impl: Ehos.Console.SettingsImpl
config :ehos, Ehos.DataAccess.Settings, impl: Ehos.DataAccess.SettingsImpl
config :ehos, Ehos.Gateway.Governance, impl: Ehos.Gateway.GovernanceImpl
config :ehos, Ehos.Gateway.Instance, impl: Ehos.Gateway.InstanceImpl
config :ehos, Ehos.Mcp.Governance, impl: Ehos.Mcp.GovernanceImpl
config :ehos, Ehos.Mcp.Applications, impl: Ehos.Mcp.ApplicationsImpl
config :ehos, Ehos.Mcp.RequestStateKey, impl: Ehos.Mcp.RequestStateKeyImpl
config :ehos, Ehos.Ei.Governance, impl: Ehos.Ei.GovernanceImpl
config :ehos, Ehos.Ei.Keys, impl: Ehos.Ei.KeysImpl
config :ehos, Ehos.Ei.Applications, impl: Ehos.Ei.ApplicationsImpl
config :ehos, Ehos.Relay.Admission, impl: Ehos.Relay.AdmissionImpl
config :ehos, Ehos.Relay.Instance, impl: Ehos.Relay.InstanceImpl
config :ehos, Ehos.Version.Settings, impl: Ehos.Version.SettingsImpl
config :ehos, Ehos.Version.History, impl: Ehos.Version.HistoryImpl
config :ehos, Ehos.Credentials.Settings, impl: Ehos.Credentials.SettingsImpl
config :ehos, Ehos.Telemetry.Settings, impl: Ehos.Telemetry.SettingsImpl
config :ehos, Ehos.Operator.Settings, impl: Ehos.Operator.SettingsImpl
# D-171, D-178: how the keeper finds an instance's pods and connects to each.
config :ehos, Ehos.Keeper.Pods, impl: Ehos.Keeper.PodsImpl
config :ehos, Ehos.Keeper.Postgres, impl: Ehos.Keeper.PostgresImpl
config :ehos, Ehos.Authority.LockScope, impl: Ehos.Authority.LockScopeImpl
config :ehos, EhosWeb.Settings, impl: EhosWeb.SettingsImpl

# D-117: the console's TLS ends at a proxy in front unless config/runtime.exs says the release ends
# it itself.
config :ehos, EhosWeb.Plugs.ForceSSL, enabled: false

# D-263: outside a pod, the server goes by its host's name.
config :ehos, Ehos.Alerts, pod: nil

# D-262: the addresses whose requests without a sign-in are not counted, which config/runtime.exs
# reads where the release ends the console's TLS.
config :ehos, EhosWeb.AnonymousCalls, uncounted: []

# Configures the endpoint
config :ehos, EhosWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  # On shutdown the endpoint stops accepting and gives open requests this long to finish. Bandit's
  # default, stated because the chart's grace period (terminationGracePeriodSeconds) is sized on it.
  http: [
    thousand_island_options: [shutdown_timeout: 15_000],
    # A LiveView message sent across several frames is bounded as one frame is on the socket
    # (EhosWeb.Endpoint): Bandit would otherwise assemble 8 MB. A frame's own limit cannot be set
    # here, since WebSockAdapter gives every socket one of 10 MB that overrides it.
    websocket_options: [max_fragmented_message_size: 262_144],
    # HTTP/1.1 only, here and on the HTTPS listener that takes these options when the governance
    # plane ends the console's TLS (EhosWeb.TLSCertificate.listener_options/4, D-117): HTTP/2 would
    # be a stack that serves EHOS nothing (EEF-CVE-2026-105659 was in it).
    http_2_options: [enabled: false]
  ],
  render_errors: [
    formats: [html: EhosWeb.ErrorHTML, json: EhosWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Ehos.PubSub,
  live_view: [signing_salt: "eaRbjb1o"]

# Configures the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :ehos, Ehos.Mailer, adapter: Swoosh.Adapters.Local

# Whether mail is sent, and from which address. Development and tests send (to the local mailbox and
# to the test adapter); production sends only when SMTP is configured (config/runtime.exs, D-36).
config :ehos, :mail, enabled: true, from: "ehos@localhost", relay: nil

# D-33: credentials name EHOS's public URL as their issuer. Development and tests sign with a key
# generated at start that lives in memory only; production reads the chart's key files
# (config/runtime.exs).
# D-44: max_lifetime is the longest credential /.well-known/ehos-issuer publishes, a value of its
# own beside the lifetime EHOS issues (Ehos.Credentials.lifetime_seconds/0), so that a change of
# lifetime can be published before it is issued. The governance plane does not start when it is
# shorter than that lifetime.
config :ehos, Ehos.Credentials,
  issuer: "http://localhost:4000",
  keys: :generate,
  max_lifetime: 600

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  ehos: [
    # D-123, #799: an ES module split into chunks, so the graph canvas's code is fetched only by
    # a page that draws with it (assets/js/app.js).
    args:
      ~w(js/app.js --bundle --splitting --format=esm --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.1.7",
  ehos: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__)
  ]

# Configures Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# What Phoenix's logs never show of a request's parameters. Matched as substrings: "token" covers
# sign-in's refresh and access tokens and its id_token_hint, and the console's sign-in link; "code"
# its authorization code and PKCE verifier; "assertion" a client's assertion (D-64).
# D-99: a secret's value travels as `value` in a request's body (#503).
config :phoenix, :filter_parameters, [
  "password",
  "secret",
  "token",
  "code",
  "assertion",
  "value",
  # D-171: what verifies a data session's password, never logged either.
  "verifier",
  # D-222: the state GitHub's redirect carries back to `/github-accounts/callback`, beside its
  # "code".
  "state"
]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
