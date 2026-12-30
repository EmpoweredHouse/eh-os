import Config

# Only in tests, remove the complexity from the password hashing algorithm
config :bcrypt_elixir, :log_rounds, 1

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :ehos, Ehos.Repo,
  # D-240: a local database without TLS has no channel to bind the login to.
  channel_binding: :disable,
  username: "ehos",
  password: "ehos",
  hostname: "localhost",
  port: 5434,
  database: "ehos_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2,
  # #960: a test's processes share its sandboxed connection, and a LiveView's query waits for the
  # test's. DBConnection's defaults drop a wait between 100 ms and about a second, and on a machine
  # running several suites at once a page crashed so, 195 ms in. Here a wait is dropped once it
  # passes two seconds, checked each second: still soon enough to show a deadlock.
  queue_target: 1_000,
  queue_interval: 1_000

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :ehos, EhosWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "fSFJz+fwcOaS8FWYRPkqVzptEM4rdPchdTH8eSl9ARdTkonjV9KyldbKTlWpUFT2",
  server: false

# In test we don't send emails
config :ehos, Ehos.Mailer, adapter: Swoosh.Adapters.Test

# D-160: the mail settings and the delivery are mocks, which Ehos.DataCase stubs with the real ones;
# a test of mail turned off or refused expects that of them.
config :ehos, Ehos.Mailer.Settings, impl: Ehos.Mailer.SettingsMock
config :ehos, Ehos.Mailer.Delivery, impl: Ehos.Mailer.DeliveryMock

# D-160: the environments' settings are a mock, which Ehos.DataCase stubs with the real ones; a test
# of other caps or quotas stubs them.
config :ehos, Ehos.Environments.Settings, impl: Ehos.Environments.SettingsMock

# D-160: the sign-in limits are a mock, which Ehos.DataCase stubs with the real ones.
config :ehos, Ehos.SignIn.Settings, impl: Ehos.SignIn.SettingsMock
# D-160, D-EI: the ei role's address is a mock too; a test that needs the role on stubs one.
config :ehos, Ehos.EiRecipients.Settings, impl: Ehos.EiRecipients.SettingsMock
config :ehos, Ehos.SignIn.ClientDocument, impl: Ehos.SignIn.ClientDocumentMock

# D-222: GitHub, and the installation's GitHub App, are mocks; a test of linking says what each answers.
config :ehos, Ehos.DeploymentIdentities.GitHub, impl: Ehos.DeploymentIdentities.GitHubMock
config :ehos, Ehos.DeploymentIdentities.GitHubApp, impl: Ehos.DeploymentIdentities.GitHubAppMock

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Tests call the health plug directly, and Ehos.HealthMock stands in for the readiness check.
config :ehos, Ehos.Health, impl: Ehos.HealthMock

# Tests exercise the operator's controllers directly; no manager talks to a cluster, and their
# calls to the API go to Ehos.Operator.KubeMock. The database jobs read their variables from
# Ehos.Operator.JobEnvironmentMock.
config :ehos, Ehos.Operator, manager: false
config :ehos, Ehos.Operator.Kube, impl: Ehos.Operator.KubeMock
config :ehos, Ehos.Operator.CollectorMetrics, impl: Ehos.Operator.CollectorMetricsMock
config :ehos, Ehos.Operator.Nats.Connector, impl: Ehos.Operator.Nats.ConnectorMock
config :ehos, Ehos.BusProxy.Nats, impl: Ehos.BusProxy.NatsMock
config :ehos, Ehos.Operator.JobEnvironment, impl: Ehos.Operator.JobEnvironmentMock

# D-160: the operator's settings for environments are a mock, stubbed with the chart's defaults
# (Ehos.SettingsStubs).
config :ehos, Ehos.Operator.Settings, impl: Ehos.Operator.SettingsMock
config :ehos, Ehos.Keeper.Pods, impl: Ehos.Keeper.PodsMock
config :ehos, Ehos.Keeper.Postgres, impl: Ehos.Keeper.PostgresMock

# The console's writes of EhosEnvironment objects go to a mock.
config :ehos, Ehos.Environments.Cluster, impl: Ehos.Environments.ClusterMock
config :ehos, Ehos.Resources.Cluster, impl: Ehos.Resources.ClusterMock
config :ehos, Ehos.Deployments.Cluster, impl: Ehos.Deployments.ClusterMock
config :ehos, Ehos.DataAccess.Cluster, impl: Ehos.DataAccess.ClusterMock
config :ehos, Ehos.Installation.Cluster, impl: Ehos.Installation.ClusterMock

# D-160: the Kubernetes client too; the tests of what sends through it against a fake API server
# stub it with Ehos.Cluster.ClientImpl.
config :ehos, Ehos.Cluster.Client, impl: Ehos.Cluster.ClientMock

# D-257: the key that encrypts the secrets of second factors, the same in every test.
config :ehos, Ehos.Accounts.SecondFactor.Vault,
  key: "vJp8gHIXlEoZ+ln3lyUcaZaMOJsqgWil8t6jSEDXXWI="

# attesto requires an https issuer (RFC 8414 §2), as a release has; tests never reach it.
config :ehos, Ehos.Credentials, issuer: "https://ehos.test"

# #553: one bindings lock per connection, since each test's sandboxed transaction sees no other's;
# a test outside the sandbox takes the installation's one lock again by stubbing
# Ehos.Authority.LockScope (Ehos.Unboxed.global_bindings_lock/1).
config :ehos, Ehos.Authority, bindings_lock: :per_connection
config :ehos, Ehos.Authority.LockScope, impl: Ehos.Authority.LockScopeMock

# D-160: the web layer's settings are a mock, which Ehos.DataCase stubs with the real ones.
config :ehos, EhosWeb.Settings, impl: EhosWeb.SettingsMock

# D-160: what the installation's chart says, and the build's commit, are mocks, which
# Ehos.DataCase stubs with the real ones. D-128: four eyes, which the chart turns on, is stubbed
# on, since the tests of promotion prove it on; those of an installation of one person stub it off
# themselves.
config :ehos, Ehos.Installation.Settings, impl: Ehos.Installation.SettingsMock
# D-212: a test that installs a license trusts a key of its own.
config :ehos, Ehos.Licensing.Release, impl: Ehos.Licensing.ReleaseMock
# D-212: the license server's address, and the calls to it, which a test stubs or expects.
config :ehos, Ehos.Licensing.Server, impl: Ehos.Licensing.ServerMock
config :ehos, Ehos.Licensing.Client, impl: Ehos.Licensing.ClientMock
config :ehos, Ehos.Console.Settings, impl: Ehos.Console.SettingsMock
config :ehos, Ehos.DataAccess.Settings, impl: Ehos.DataAccess.SettingsMock
config :ehos, Ehos.Gateway.Governance, impl: Ehos.Gateway.GovernanceMock
config :ehos, Ehos.Gateway.Instance, impl: Ehos.Gateway.InstanceMock
config :ehos, Ehos.Mcp.Governance, impl: Ehos.Mcp.GovernanceMock
config :ehos, Ehos.Mcp.Applications, impl: Ehos.Mcp.ApplicationsMock
config :ehos, Ehos.Mcp.RequestStateKey, impl: Ehos.Mcp.RequestStateKeyMock
config :ehos, Ehos.Ei.Governance, impl: Ehos.Ei.GovernanceMock
config :ehos, Ehos.Ei.Keys, impl: Ehos.Ei.KeysMock
config :ehos, Ehos.Ei.Applications, impl: Ehos.Ei.ApplicationsMock
config :ehos, Ehos.Relay.Admission, impl: Ehos.Relay.AdmissionMock
config :ehos, Ehos.Relay.Instance, impl: Ehos.Relay.InstanceMock
config :ehos, Ehos.Version.Settings, impl: Ehos.Version.SettingsMock

# D-160: the history `mix ehos.release.file` reads is a mock, which its test expects.
config :ehos, Ehos.Version.History, impl: Ehos.Version.HistoryMock

# D-160: the credentials' settings are a mock, which Ehos.DataCase stubs with the real ones.
config :ehos, Ehos.Credentials.Settings, impl: Ehos.Credentials.SettingsMock

# Sign-in's clients come from a mock; a release derives them from deployments
# (Ehos.SignIn.Clients).
config :ehos, Ehos.SignIn.Clients, impl: Ehos.SignIn.ClientsMock

# D-160: DNS is a mock, so no test resolves a name; the clock and the rate limiter are mocks that
# each test's case stubs with the real ones (Ehos.DataCase), so a test says what time it is, or
# that a call is refused.
config :ehos, Ehos.Clock, impl: Ehos.ClockMock
config :ehos, Ehos.DNS, impl: Ehos.DNSMock
config :ehos, Ehos.RateLimit, impl: Ehos.RateLimitMock
config :ehos, Ehos.Environments.ShownStatus, impl: Ehos.Environments.ShownStatusMock

# Tests make the poller's passes themselves (Ehos.Deployments.Poller.pass/1), render the domain
# feed themselves (Ehos.DomainFeed.render_next/1), take ephemeral
# environments down themselves (Ehos.EnvironmentLifecycle.expire_due/1), check the DNS records themselves
# (Ehos.Installation.Domain.Checker.pass/0) and the mapped domains themselves
# (Ehos.Domains.Checker.pass/0), prune ended sign-in sessions themselves
# (Ehos.SignIn.prune_ended_sessions/0), ask the database for the trusted repositories, whose rows
# are each test's own, start their own licensing process (Ehos.Licensing.Node), flush the
# counters themselves, and make the passes of the alerts (Ehos.Alerts.Watch.pass/2).
config :ehos, Ehos.Application,
  starts: [
    poller: false,
    domain_feed: false,
    environment_expirer: false,
    build_expirer: false,
    role_binding_expirer: false,
    changes_outside: false,
    domain_checker: false,
    mapping_checker: false,
    data_sessions: false,
    pruner: false,
    trusted: false,
    licensing: false,
    refusals_flush: false,
    unrecorded_flush: false,
    alerts: false
  ]

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# D-99: OpenBao is a mock; its implementation's own test logs in with a token of the tests' own, at
# an OpenBao it stubs the settings with (Ehos.OpenBao).
config :ehos, Ehos.Cluster.SecretStore, impl: Ehos.Cluster.SecretStoreMock
config :ehos, Ehos.Cluster.SecretStoreSettings, impl: Ehos.Cluster.SecretStoreSettingsMock

# D-110: GitHub's OIDC keys are a mock's, which test/test_helper.exs serves for the run; the trusted
# repositories are asked of the database, whose rows are each test's own, and refused exchanges are
# written only when a test flushes them.
config :ehos, Ehos.DeploymentIdentities.GitHubJWKS, impl: Ehos.DeploymentIdentities.GitHubJWKSMock

# #464: the log store is a mock; its implementation's own test reaches Req.Test's, at an address
# and with a password it stubs the telemetry's settings with. D-160: those settings are a mock,
# which Ehos.DataCase stubs with the real ones.
config :ehos, Ehos.Telemetry.Store, impl: Ehos.Telemetry.StoreMock
config :ehos, Ehos.Telemetry.Settings, impl: Ehos.Telemetry.SettingsMock

# D-117: how long the console's TLS listener waits for a handshake, short enough for a test to see
# it end and long enough for one on a busy machine (#2788), and how many connections one client may
# hold, few enough for a test to reach.
config :ehos, EhosWeb.TLSTransport, handshake_timeout: 5_000, connections_per_client: 3
