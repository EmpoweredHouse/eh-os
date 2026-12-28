import Config

# D-66: the conformance build, which only `mix ehos.conformance` builds, to run the OpenID
# Foundation's suite against EHOS. It differs from what a release serves in one rule alone: the
# suite's two clients, named below, may omit PKCE, since its OpenID Connect plans send none. That
# is read at compile time (Ehos.SignIn), so a release, compiled without it, has no such branch.

config :ehos, Ehos.Repo,
  # D-240: a local database without TLS has no channel to bind the login to.
  channel_binding: :disable,
  username: "ehos",
  password: "ehos",
  hostname: "localhost",
  port: 5434,
  database: "ehos_conformance",
  pool_size: 10

# The run's directory, which each run empties: its certificate, the clients the seed writes, the
# suite's runner and its results.
dir = Path.expand("../_build/conformance-run", __DIR__)

# D-257: a key of its own for each run, as the run's database is.
config :ehos, Ehos.Accounts.SecondFactor.Vault, key: Base.encode64(:crypto.strong_rand_bytes(32))

# The suite's containers reach EHOS through Docker's host gateway, by this name.
config :ehos, Ehos.Credentials,
  issuer: "https://host.docker.internal:4443",
  keys: :generate

config :ehos, EhosWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4080],
  https: [
    # Every interface: on Linux the suite's containers reach the host through Docker's bridge, not
    # loopback. A run's data and keys are its own, made for it and dropped by the next.
    ip: {0, 0, 0, 0},
    port: 4443,
    keyfile: Path.join(dir, "ehos_key.pem"),
    certfile: Path.join(dir, "ehos.pem"),
    # HTTP/1.1 alone, as the release serves (config/config.exs): a listener's Bandit options are
    # its own, so the `http:` one's do not reach this one (EEF-CVE-2026-105659).
    http_2_options: [enabled: false]
  ],
  check_origin: false,
  # A run's sessions are its own: a new key each time the build is started.
  secret_key_base: Base.encode64(:crypto.strong_rand_bytes(48)),
  server: true

config :ehos, Ehos.SignIn.Clients, impl: Ehos.Conformance.Clients

config :ehos, Ehos.SignIn,
  conformance: true,
  pkce_optional: ["office/conformance", "office/conformance-second"]

config :ehos, Ehos.Conformance, dir: dir, clients_file: Path.join(dir, "clients.json")

# Nothing is deployed: the clients are the suite's, and no operator runs.
config :ehos, Ehos.Application,
  starts: [
    poller: false,
    environment_expirer: false,
    build_expirer: false,
    role_binding_expirer: false,
    domain_checker: false,
    mapping_checker: false,
    data_sessions: false,
    alerts: false
  ]

config :logger, :default_formatter, format: "[$level] $message\n"
config :logger, level: :info
config :phoenix, :plug_init_mode, :runtime
config :ehos, Ehos.Mailer, adapter: Swoosh.Adapters.Local
config :swoosh, :api_client, false
