import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/ehos start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :ehos, EhosWeb.Endpoint, server: true
end

# The environment, read once: the settings below are each read from it by the module they are for,
# inside Ehos.ProcessEnvironment.read!/1, so that an error prints neither the map nor a value
# from it (#1398). A setting read alone, with System.get_env/1, is outside it.
env = System.get_env()

# D-26: one image, two roles. The operator needs neither a database nor an endpoint, so the
# settings for those are only read, and only required, in the governance role.
role = Ehos.Role.from_env(env["EHOS_ROLE"], config_env())
config :ehos, :role, role

if config_env() == :prod and role == :operator do
  # In the cluster the operator acts as its own service account, in the namespace the pod runs in.
  config :ehos, Ehos.Operator,
    conn: :service_account,
    watch_namespace: System.get_env("BONNY_POD_NAMESPACE", Ehos.Cluster.namespace())
end

# D-55: what the operator makes for every environment, from the chart. In the cluster it cannot
# realise one without it, so its manager refuses to start and says why (Ehos.Operator.children/1);
# any other command in the role, such as bin/migrate's refusal, still runs. Run by hand in
# development, it has none, and reports each environment `NotConfigured` instead. Tests stub them
# (Ehos.Operator.Settings).
if config_env() != :test and role == :operator do
  case Ehos.ProcessEnvironment.read!(fn -> Ehos.Operator.Environment.from_env(env) end) do
    {:ok, settings} ->
      config :ehos, Ehos.Operator, environment: settings

    {:error, message} ->
      config :ehos, Ehos.Operator, environment: nil
      if config_env() == :prod, do: config(:ehos, Ehos.Operator, environment_error: message)
  end
end

# D-206: the NATS server the chart installs when the installation runs events. A value the operator
# cannot read stops its manager, as an environment's settings do.
if config_env() != :test and role == :operator do
  case Ehos.ProcessEnvironment.read!(fn -> Ehos.Operator.Nats.Settings.from_env(env) end) do
    {:ok, settings} ->
      config :ehos, Ehos.Operator, nats: settings

    {:error, message} ->
      if config_env() == :prod, do: config(:ehos, Ehos.Operator, nats_error: message)
  end
end

# D-171, D-178: the instances the keeper keeps and where their certificates are, from the chart. A
# keeper given none, or a value it cannot read, refuses to start and says why (Ehos.Keeper.children/1).
if config_env() != :test and role == :keeper do
  case Ehos.ProcessEnvironment.read!(fn -> Ehos.Keeper.Settings.from_env(env) end) do
    {:ok, settings} -> config :ehos, Ehos.Keeper, settings: settings
    {:error, message} -> config :ehos, Ehos.Keeper, settings_error: message
  end
end

# D-149, D-179: the data gateway's settings from the chart; one it cannot read stops it, saying why
# (Ehos.Gateway.children/1). Each source address holds at most so many of its connections.
if config_env() != :test and role == :gateway do
  case Ehos.ProcessEnvironment.read!(fn -> Ehos.Gateway.Settings.from_env(env) end) do
    {:ok, settings} ->
      config :ehos, Ehos.Gateway, settings: settings

      config :ehos, EhosWeb.TLSTransport, connections_per_client: settings.connections_per_client

    {:error, message} ->
      config :ehos, Ehos.Gateway, settings_error: message
  end
end

# D-214: the mcp role's settings from the chart; one it cannot read stops it, saying why
# (Ehos.Mcp.children/1).
if config_env() != :test and role == :mcp do
  case Ehos.ProcessEnvironment.read!(fn -> Ehos.Mcp.Settings.from_env(env) end) do
    {:ok, settings} -> config :ehos, Ehos.Mcp, settings: settings
    {:error, message} -> config :ehos, Ehos.Mcp, settings_error: message
  end
end

# The ei role's settings from the chart; one it cannot read stops it, saying why
# (Ehos.Ei.children/1).
if config_env() != :test and role == :ei do
  case Ehos.ProcessEnvironment.read!(fn -> Ehos.Ei.Settings.from_env(env) end) do
    {:ok, settings} -> config :ehos, Ehos.Ei, settings: settings
    {:error, message} -> config :ehos, Ehos.Ei, settings_error: message
  end
end

# D-194: the instances the data relay connects to, from the chart; settings it cannot read stop it,
# saying why (Ehos.Relay.children/1).
if config_env() != :test and role == :relay do
  case Ehos.ProcessEnvironment.read!(fn -> Ehos.Relay.Settings.from_env(env) end) do
    {:ok, settings} -> config :ehos, Ehos.Relay, settings: settings
    {:error, message} -> config :ehos, Ehos.Relay, settings_error: message
  end
end

# D-206, D-210: the bus proxy's configuration, which the operator writes; one it cannot read stops it,
# saying why (Ehos.BusProxy.children/1).
if config_env() != :test and role == :bus_proxy do
  case Ehos.ProcessEnvironment.read!(fn -> Ehos.BusProxy.Settings.from_env(env) end) do
    {:ok, settings} -> config :ehos, Ehos.BusProxy, settings: settings
    {:error, message} -> config :ehos, Ehos.BusProxy, settings_error: message
  end
end

# D-99: OpenBao, which the chart mounts a token for in the governance plane's server and in the
# operator, each with the role it logs in as; without it, secrets are neither set nor given.
if config_env() == :prod do
  if url = System.get_env("EHOS_SECRETS_URL") do
    config :ehos, Ehos.Cluster.SecretStore,
      openbao: %{
        url: url,
        role: System.fetch_env!("EHOS_SECRETS_ROLE"),
        ca_file: System.fetch_env!("EHOS_SECRETS_CA_FILE"),
        token_file: System.fetch_env!("EHOS_SECRETS_TOKEN_FILE")
      }
  end
end

if port = System.get_env("HEALTH_PORT") do
  config :ehos, EhosWeb.Health, port: String.to_integer(port)
end

# The governance plane's settings from the chart, each read by the module it is for, which says
# what it takes and raises on a value it cannot read, so the governance role, its migrations
# included, does not start on one. The chart gives them to that role alone
# (`ehos.governanceEnv`); unset, each is its module's default, but the data resources, which
# config/config.exs (none) and config/dev.exs name.

Ehos.ProcessEnvironment.read!(fn ->
  # D-54: the data resources the chart installs, which bin/migrate registers.
  config :ehos, Ehos.Resources, Ehos.Resources.from_env!(env)
  # D-116: the longest a person's database session lasts, as the chart's dataAccess says, or its
  # default when it says nothing, as in development and the tests.
  config :ehos, Ehos.DataAccess, Ehos.DataAccess.from_env!(env)
  # D-143: production's quota and limits, which a deployment is counted against.
  quotas = Ehos.Environments.Quotas.from_env!(env)
  config :ehos, Ehos.Environments.Quotas, quotas
  # D-98: how long ephemeral environments live and how many there may be; the ceiling the chart
  # leaves out is production's quota (#1266).
  config :ehos,
         Ehos.Environments.Ephemeral,
         Ehos.Environments.Ephemeral.from_env!(env, quotas[:settings].quota)

  # D-113: how long a sign-in to an application lasts, as the chart's `governance.signIn` sets it.
  config :ehos, Ehos.SignIn.Client, Ehos.SignIn.Client.from_env!(env)
  # D-125: the governance plane reaches the internet only through the chart's proxy, which admits
  # GitHub's token host and the hosts of the AI assistants' clients; TLS is still verified against
  # each host's name, through the tunnel.
  config :ehos, Ehos.EgressProxy, Ehos.EgressProxy.from_env!(env)
  # D-222: the GitHub App through which a person links their GitHub account, where the
  # installation registered one; none otherwise, and no one can link.
  config :ehos,
         Ehos.DeploymentIdentities.GitHubApp,
         Ehos.DeploymentIdentities.GitHubApp.from_env!(env)

  # D-212: the license server the installation registers with and reports to; none turns the call
  # off.
  config :ehos, Ehos.Licensing.Server, Ehos.Licensing.Server.from_env!(env)

  # #464: the log store the chart runs, when the installation keeps logs. The password is read at
  # each reading, so a new one needs no restart.
  config :ehos, Ehos.Telemetry, Ehos.Telemetry.from_env!(env)
  # D-162: the values of the company's DNS records; D-105, D-128: four eyes on promotions, off
  # unless the chart turns it on.
  config :ehos, Ehos.Installation, Ehos.Installation.from_env!(env)
  # D-90: what the installer said the installation is, shown on the Installation page and in mail.
  config :ehos, Ehos.Console, Ehos.Console.from_env!(env)

  # D-149: the governance plane's internal listener for the data gateway, where the chart runs one.
  config :ehos, :internal_listener, EhosWeb.Internal.from_env!(env)
  # D-EI: the ei role's address, where the chart runs the role; none otherwise.
  config :ehos, Ehos.EiRecipients, Ehos.EiRecipients.Settings.from_env!(env)

  # D-263: the pod this server runs in, by which the next one finds a restart.
  config :ehos, Ehos.Alerts, pod: env["POD_NAME"]
  # D-91: the commit the image was built from, which its build gives it.
  config :ehos, Ehos.Version, Ehos.Version.from_env!(env)
end)

if config_env() == :prod and role == :governance do
  # D-55: the server writes EHOS objects as its own service account.
  config :ehos, Ehos.Environments.Cluster, conn: :service_account

  # #1457: the URL is checked before Ecto reads it, whose refusal would print the password.
  # D-30: encrypted and verified, against the given CA or the system's trust store, unless
  # DATABASE_TLS=disable. D-240: the login bound to the TLS channel unless
  # DATABASE_CHANNEL_BINDING lowers it.
  repo = Ehos.ProcessEnvironment.read!(fn -> Ehos.Repo.from_env!(env) end)

  # For machines with several cores, consider starting multiple pools of `pool_size`
  # (`pool_count: 4`).
  config :ehos, Ehos.Repo, repo

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"
  port = String.to_integer(System.get_env("PORT") || "4000")

  # The address people reach the console at, which links in mail and invitations carry. It is
  # HTTPS on 443 unless the chart says otherwise. When it is HTTPS the session cookie is `Secure`
  # (EhosWeb.Endpoint.session_options/0), and a socket is accepted from that origin only.
  url_scheme = System.get_env("PHX_URL_SCHEME") || "https"
  url_port = String.to_integer(System.get_env("PHX_URL_PORT") || "443")

  # D-117: the governance plane ends the console's TLS itself, with the certificate the chart
  # mounts, so the ingress controller passes the console's address through unopened. Its plain-HTTP
  # listener then only redirects, and an answer over HTTPS carries HSTS, by the listener a request
  # came in on. Without it, TLS ends at a proxy in front, which redirects instead.
  tls_directory = System.get_env("EHOS_TLS_DIR")

  if tls_directory do
    with {:error, message} <- EhosWeb.Endpoint.check_tls_scheme(tls_directory, url_scheme),
         do: raise(message)

    config :ehos, EhosWeb.TLSCertificate,
      directory: tls_directory,
      port: String.to_integer(System.get_env("EHOS_TLS_PORT") || "4443")

    # How many connections one client may hold open, as the ingress controller's PROXY header
    # names it.
    connections_per_client =
      case Integer.parse(System.get_env("EHOS_TLS_CONNECTIONS_PER_CLIENT") || "100") do
        {limit, ""} when limit >= 1 ->
          limit

        _other ->
          raise "EHOS_TLS_CONNECTIONS_PER_CLIENT must be a whole number of at least 1: below it, " <>
                  "every connection to the console would be refused"
      end

    config :ehos, EhosWeb.TLSTransport, connections_per_client: connections_per_client

    # D-262: the addresses whose requests without a sign-in are not counted.
    uncounted =
      case EhosWeb.AddressRanges.parse(System.get_env("EHOS_UNCOUNTED_ADDRESSES") || "") do
        {:ok, ranges} ->
          ranges

        {:error, part} ->
          raise "EHOS_UNCOUNTED_ADDRESSES must list addresses or ranges, such as 203.0.113.7 or " <>
                  "198.51.100.0/24, not #{inspect(part)}"
      end

    config :ehos, EhosWeb.AnonymousCalls, uncounted: uncounted
  end

  config :ehos, EhosWeb.Plugs.ForceSSL, enabled: tls_directory != nil and url_scheme == "https"

  # D-33: the issuer is the console's public address, and the keys are the files the chart mounts
  # into the server. They are read when the server starts, which fails without them; a release
  # command such as bin/migrate needs none.
  config :ehos, Ehos.Credentials,
    issuer: URI.to_string(%URI{scheme: url_scheme, host: host, port: url_port}),
    keys: {:directory, System.get_env("SIGNING_KEYS_DIR")}

  # D-257: the key that encrypts the secrets of second factors, from a Secret the chart makes. It is
  # checked when the governance plane starts, which fails without it; a release command such as
  # bin/migrate needs none, and Ehos.Release.check_second_factor_key/0 checks it itself.
  config :ehos, Ehos.Accounts.SecondFactor.Vault, key: System.get_env("SECOND_FACTOR_KEY")

  config :ehos, EhosWeb.Endpoint,
    url: [host: host, port: url_port, scheme: url_scheme],
    # The exact public origin, scheme included, so a page served over plain HTTP cannot open the
    # console's socket (D-45's review), where TLS ends at a proxy in front and plain HTTP is not
    # redirected (EhosWeb.Endpoint.ForceSSLFirst, #847).
    check_origin: [URI.to_string(%URI{scheme: url_scheme, host: host, port: url_port})],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0},
      port: port
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :ehos, EhosWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :ehos, EhosWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # D-36: mail goes over SMTP, verified TLS unless SMTP_TLS=disable. Without SMTP_HOST nothing is
  # sent, and the console says so where it would have mailed.
  {mailer, mail} =
    Ehos.ProcessEnvironment.read!(fn -> Ehos.Mailer.Settings.from_env!(env, host) end)

  if mailer, do: config(:ehos, Ehos.Mailer, mailer)
  config :ehos, :mail, mail
end
