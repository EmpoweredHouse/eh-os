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

# D-91: the commit the image was built from, which its build gives it; unset or empty elsewhere.
case System.get_env("EHOS_COMMIT") do
  commit when commit in [nil, ""] -> :ok
  commit -> config :ehos, :commit, commit
end

# D-26: one image, two roles. The operator needs neither a database nor an endpoint, so the
# settings for those are only read, and only required, in the governance role.
role = Ehos.Role.from_env(System.get_env("EHOS_ROLE"), config_env())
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
# development, it reports each environment `NotConfigured` instead.
if config_env() != :test and role == :operator do
  case Ehos.Operator.Environment.from_env(System.get_env()) do
    {:ok, settings} ->
      config :ehos, Ehos.Operator, environment: settings

    {:error, message} ->
      if config_env() == :prod, do: config(:ehos, Ehos.Operator, environment_error: message)
  end
end

# D-99: OpenBao, which the chart mounts a token for in the governance plane's server and in the
# operator, each with the role it logs in as; without it, secrets are neither set nor given.
if config_env() == :prod do
  if url = System.get_env("EHOS_SECRETS_URL") do
    config :ehos, Ehos.Cluster.SecretStore,
      url: url,
      role: System.fetch_env!("EHOS_SECRETS_ROLE"),
      ca_file: System.fetch_env!("EHOS_SECRETS_CA_FILE"),
      token_file: System.fetch_env!("EHOS_SECRETS_TOKEN_FILE")
  end
end

if port = System.get_env("HEALTH_PORT") do
  config :ehos, EhosWeb.Health, port: String.to_integer(port)
end

# D-54: the data resources the chart installs, which bin/migrate registers. A list that cannot be
# read stops the governance role, since a register that disagreed with the chart would bind
# environments to what is not there.
if role == :governance do
  if json = System.get_env("EHOS_DATA_RESOURCES") do
    case Ehos.Resources.settings(json) do
      {:ok, entries} -> config :ehos, Ehos.Resources, entries: entries
      {:error, message} -> raise "EHOS_DATA_RESOURCES: #{message}"
    end
  end
end

# D-98: how long ephemeral environments live and how many there may be. Settings that cannot be read
# stop the governance role, as the data resources' list does.
if role == :governance do
  if json = System.get_env("EHOS_EPHEMERAL") do
    case Ehos.Environments.Ephemeral.settings(json) do
      {:ok, settings} -> config :ehos, Ehos.Environments.Ephemeral, settings: settings
      {:error, message} -> raise "EHOS_EPHEMERAL: #{message}"
    end
  end
end

# D-105: four eyes on promotions, on unless the chart turns it off. Anything but "true" or "false"
# stops the governance role, so a mistyped value never turns it off.
if role == :governance do
  case System.get_env("EHOS_PROMOTION_FOUR_EYES") do
    nil -> :ok
    "true" -> config :ehos, Ehos.Promotions, four_eyes: true
    "false" -> config :ehos, Ehos.Promotions, four_eyes: false
    other -> raise "EHOS_PROMOTION_FOUR_EYES must be true or false, not #{inspect(other)}"
  end
end

# D-113: how long a sign-in to an application lasts, as the chart's `governance.signIn` sets it, in
# seconds. Both or neither; a value that cannot be read stops the governance role, so a mistyped one
# never leaves D-66's limits in force unnoticed.
if role == :governance do
  case {System.get_env("EHOS_SIGN_IN_ABSOLUTE"), System.get_env("EHOS_SIGN_IN_IDLE")} do
    {nil, nil} ->
      :ok

    {absolute, idle} when is_binary(absolute) and is_binary(idle) ->
      case Ehos.SignIn.Client.workload_limits(absolute, idle) do
        {:ok, limits} -> config :ehos, Ehos.SignIn.Client, workload_limits: limits
        {:error, message} -> raise "EHOS_SIGN_IN_ABSOLUTE, EHOS_SIGN_IN_IDLE: #{message}"
      end

    _one ->
      raise "EHOS_SIGN_IN_ABSOLUTE and EHOS_SIGN_IN_IDLE are set together or not at all"
  end
end

# D-90: what the installer said the installation is, shown on the Installation page. A description
# that cannot be read stops the governance role, as the data resources' list does.
if role == :governance do
  if json = System.get_env("EHOS_INSTALLATION") do
    case Ehos.Installation.settings(json) do
      {:ok, description} -> config :ehos, Ehos.Installation, description: description
      {:error, message} -> raise "EHOS_INSTALLATION: #{message}"
    end
  end
end

if config_env() == :prod and role == :governance do
  # D-55: the server writes EHOS objects as its own service account.
  config :ehos, Ehos.Environments.Cluster, conn: :service_account

  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  # D-30: encrypted and verified, against the given CA or the system's trust store, unless
  # DATABASE_TLS=disable.
  ssl =
    Ehos.Repo.TLS.from_env(
      System.get_env("DATABASE_TLS"),
      System.get_env("DATABASE_CA_CERT_FILE")
    )

  config :ehos, Ehos.Repo,
    ssl: ssl,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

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

  # D-45: when TLS ends at EHOS's own Ingress, plain HTTP is redirected and HSTS sent. Not when it
  # ends at a proxy in front, where the Ingress sees HTTP and a redirect would loop.
  config :ehos, EhosWeb.Plugs.ForceSSL,
    enabled: System.get_env("PHX_FORCE_SSL") == "true" and url_scheme == "https"

  # D-33: the issuer is the console's public address, and the keys are the files the chart mounts
  # into the server. They are read when the server starts, which fails without them; a release
  # command such as bin/migrate needs none.
  config :ehos, Ehos.Credentials,
    issuer: URI.to_string(%URI{scheme: url_scheme, host: host, port: url_port}),
    keys: {:directory, System.get_env("SIGNING_KEYS_DIR")}

  # #464: the log store the chart runs, when the installation keeps logs; without it, a reading
  # says the logs are unavailable. The password is read at each reading, so a new one needs no
  # restart.
  if url = System.get_env("EHOS_TELEMETRY_STORE_URL") do
    config :ehos, Ehos.Telemetry,
      url: url,
      password_file: System.fetch_env!("EHOS_TELEMETRY_STORE_PASSWORD_FILE")
  end

  config :ehos, EhosWeb.Endpoint,
    url: [host: host, port: url_port, scheme: url_scheme],
    # The exact public origin, scheme included, so a page served over plain HTTP cannot open the
    # console's socket (D-45's review): sockets are dispatched before EhosWeb.Plugs.ForceSSL.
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
  case Ehos.Mailer.SMTP.from_env(System.get_env()) do
    {:ok, mailer, from} ->
      config :ehos, Ehos.Mailer, mailer
      config :ehos, :mail, enabled: true, from: from

    :disabled ->
      config :ehos, :mail, enabled: false, from: "ehos@#{host}"

    {:error, reason} ->
      raise reason
  end
end
