import Config

# Only in tests, remove the complexity from the password hashing algorithm
config :bcrypt_elixir, :log_rounds, 1

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :ehos, Ehos.Repo,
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

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Tests call the health plug directly, and Ehos.HealthMock stands in for the readiness check.
config :ehos, Ehos.Health, impl: Ehos.HealthMock

# Tests exercise the operator's controllers directly; no manager talks to a cluster, and their
# calls to the API go to Ehos.Operator.KubeMock.
config :ehos, Ehos.Operator, manager: false
config :ehos, Ehos.Operator.Kube, impl: Ehos.Operator.KubeMock

# D-160: the operator's settings for environments are a mock, stubbed with the chart's defaults
# (Ehos.SettingsStubs).
config :ehos, Ehos.Operator.Settings, impl: Ehos.Operator.SettingsMock

# The console's writes of EhosEnvironment objects go to a mock.
config :ehos, Ehos.Environments.Cluster, impl: Ehos.Environments.ClusterMock
config :ehos, Ehos.Deployments.Cluster, impl: Ehos.Deployments.ClusterMock
config :ehos, Ehos.Installation.Cluster, impl: Ehos.Installation.ClusterMock

# attesto requires an https issuer (RFC 8414 §2), as a release has; tests never reach it.
config :ehos, Ehos.Credentials, issuer: "https://ehos.test"

# #553: one bindings lock per connection, since each test's sandboxed transaction sees no other's;
# a test outside the sandbox sets it back (Ehos.Unboxed.global_bindings_lock/1).
config :ehos, Ehos.Authority, bindings_lock: :per_connection

# D-128: four eyes is off unless an installation turns it on. It is a mock, which Ehos.DataCase
# stubs on, since the tests of promotion prove it on; those of an installation of one person stub
# it off themselves.
config :ehos, Ehos.Promotions.Settings, impl: Ehos.Promotions.SettingsMock

# D-160: what the installation's chart says, and the build's commit, are mocks, which
# Ehos.DataCase stubs with the real ones.
config :ehos, Ehos.Installation.Settings, impl: Ehos.Installation.SettingsMock
config :ehos, Ehos.Version.Settings, impl: Ehos.Version.SettingsMock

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

# Tests make the poller's passes themselves (Ehos.Deployments.Poller.pass/1).
config :ehos, Ehos.Deployments.Poller, enabled: false

# Tests take ephemeral environments down themselves (Ehos.Environments.expire_due/1).
config :ehos, Ehos.Environments.Expirer, enabled: false
config :ehos, Ehos.Builds.Expirer, enabled: false
config :ehos, Ehos.Installation.Domain.Checker, enabled: false

# Tests prune ended sign-in sessions themselves (Ehos.SignIn.prune_ended_sessions/0).
config :ehos, Ehos.SignIn.Pruner, enabled: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# D-99: OpenBao is a mock; its implementation's own test logs in with a token of the tests' own.
config :ehos, Ehos.Cluster.SecretStore,
  impl: Ehos.Cluster.SecretStoreMock,
  url: "https://openbao.test:8200",
  role: "ehos-governance",
  token_file: Path.expand("../test/support/secrets-token", __DIR__)

# D-110: GitHub's OIDC keys are a mock's, which test/test_helper.exs serves for the run; the trusted
# repositories are asked of the database, whose rows are each test's own, and refused exchanges are
# written only when a test flushes them.
config :ehos, Ehos.DeploymentIdentities.GitHubJWKS, impl: Ehos.DeploymentIdentities.GitHubJWKSMock

config :ehos, Ehos.DeploymentIdentities.Trusted, enabled: false
config :ehos, Ehos.DeploymentIdentities.Refusals, interval_ms: nil
config :ehos, Ehos.Audit.Unrecorded, interval_ms: nil

# #464: the log store is a mock; its implementation's own test reaches Req.Test's, at an address
# and with a password it stubs the telemetry's settings with. D-160: those settings are a mock,
# which Ehos.DataCase stubs with the real ones.
config :ehos, Ehos.Telemetry.Store, impl: Ehos.Telemetry.StoreMock
config :ehos, Ehos.Telemetry.Settings, impl: Ehos.Telemetry.SettingsMock

# D-117: how long the console's TLS listener waits for a handshake, short enough for a test to see
# it end, and how many connections one client may hold, few enough for a test to reach.
config :ehos, EhosWeb.TLSTransport, handshake_timeout: 2_000, connections_per_client: 3
