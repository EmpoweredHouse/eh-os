defmodule Ehos.SignIn.Client do
  @moduledoc """
  A client of EHOS's provider: one workload in one environment that signs people in (D-64), as
  its manifest declares `sign_in`, or calls EHOS's API as itself, as it asks
  `needs.people: read` or `needs.mail`, or both.

  - `client_id` is `<application>/<environment>` (`Ehos.Operator.Workload.client_id/1`);
  - `redirect_uri` is the address a sign-in returns to, `https://<the host the workload's pages
    are at>/auth/ehos/callback`, compared as an exact string: the address EHOS assigned the
    workload, or the domain mapped to it once that mapping is *Active*;
  - `post_logout_redirect_uri` is where a sign-out returns, derived from the same host;
  - `other_redirect_uris` and `other_post_logout_redirect_uris` are the addresses a sign-in and a
    sign-out may return to as well, while a mapping moves the workload between two hosts: the
    mapped domain's at *Switching* and while a removal rolls it back. Empty otherwise;
  - `auth_method` is how it proves itself at the token endpoint: `:private_key_jwt`, an assertion
    signed by a key of `jwks`, or `:none`, its `client_id` and the PKCE verifier alone;
  - `jwks` holds the public keys the client signs its assertions with (`private_key_jwt`), and
    `jwks_uri` where EHOS fetched them, for a listed assistant's client (D-219);
  - `own` is the audience of the workload's own application, `<application>/<environment>`, or
    `nil` for a workload that is no application's;
  - `resources` maps each address a request may name as `resource` (RFC 8707) to the audience EHOS
    issues a credential for there: the client's own application, and the applications it may get
    credentials for;
  - `grant_types` are those its deployment allows: `authorization_code` and
    `refresh_token` when it signs people in, `client_credentials` when it reads the people;
  - `workload` is its application's and environment's ids, `{application_id, environment_id}`,
    for a client that reads the people, whose workload takes its credential.

  A client that signs nobody in has no addresses: `redirect_uri` and `post_logout_redirect_uri`
  are nil, and `resources` is empty.

  `kind` is `:workload` for all of these, and `:terminal` for the one client that is not a
  workload, `ehosctl` (D-89): public, with no key, returning to a loopback address on any port,
  and getting a credential for EHOS's API or for any application × environment where a role is
  bound to the person, named at each renewal. Its sign-in is its own, apart from the browser's,
  and has limits of its own (`limits/1`).

  `kind` is `:assistant` for an AI assistant's client (D-214), getting only the assistant token,
  for the `mcp` role's address, under the scopes the person consented to. The one built in is
  `mcp-inspector`, public, a program on the person's computer that returns to a loopback address
  on any port at `/oauth/callback`, while the installation turns it on. A listed one (`listed/4`)
  is named by its document's URL, returns to a redirect URI its document lists, and is a program
  on the person's computer when the installation marked it so. It is public, or proves itself
  with `private_key_jwt` when its document says so, with the keys at the document's `jwks_uri`
  (D-219).

  `kind` is `:recipient` for a recipient of the `ei` role (D-EI), `recipient:<id>`: it signs nobody
  in, proves itself with `private_key_jwt` by one of its keys, which `jwks` holds, and takes only
  the client credentials grant, for the `ei` role's address. `recipient` is the recipient as
  `Ehos.EiRecipients.client/1` gives it, and `key_id` the `kid` of the key that signed its
  assertion, once the token endpoint has verified it with that key alone.

  `on_computer` is whether the client is a program on the person's computer: the terminal,
  `mcp-inspector`, and a listed client marked so. Any program there can present its `client_id`
  and catch its code (RFC 8252 §8.6), so the person is told, and its sign-in is recorded as a
  loopback one.
  """

  alias Ehos.SignIn.Settings

  @sign_in ["authorization_code", "refresh_token"]

  # D-66: a workload's sign-in's absolute and idle limits, in seconds, unless the installation sets
  # its own (D-113). D-89: the terminal's.
  @workload_limits %{absolute: 12 * 60 * 60, idle: 60 * 60}
  @terminal_limits %{absolute: 7 * 24 * 60 * 60, idle: 3 * 24 * 60 * 60}
  # D-214: an assistant's, the longest an installation may set; `mcp-inspector`'s lasts a day.
  @assistant_limits %{absolute: 7 * 24 * 60 * 60, idle: 24 * 60 * 60}
  @inspector_absolute 24 * 60 * 60
  @inspector Ehos.SignInSessions.inspector_client_id()
  # D-113: what the chart may give a workload's limits.
  @min_limit 60
  @max_limit 366 * 24 * 60 * 60

  @enforce_keys [:client_id, :redirect_uri, :post_logout_redirect_uri, :jwks, :own, :resources]
  defstruct @enforce_keys ++
              [
                other_redirect_uris: [],
                other_post_logout_redirect_uris: [],
                grant_types: @sign_in,
                workload: nil,
                kind: :workload,
                on_computer: false,
                auth_method: :private_key_jwt,
                jwks_uri: nil,
                recipient: nil,
                key_id: nil
              ]

  @type t :: %__MODULE__{
          client_id: String.t(),
          redirect_uri: String.t() | nil,
          post_logout_redirect_uri: String.t() | nil,
          other_redirect_uris: [String.t()],
          other_post_logout_redirect_uris: [String.t()],
          jwks: map(),
          own: String.t() | nil,
          resources: %{optional(String.t()) => String.t()},
          grant_types: [String.t()],
          workload: {Ecto.UUID.t(), Ecto.UUID.t()} | nil,
          kind: :workload | :terminal | :assistant | :recipient,
          on_computer: boolean(),
          auth_method: :private_key_jwt | :none,
          jwks_uri: String.t() | nil,
          recipient:
            %{id: Ecto.UUID.t(), name: String.t(), pseudonym_generation: pos_integer()} | nil,
          key_id: String.t() | nil
        }

  @typedoc """
  How a listed client proves itself: `:none`, or `private_key_jwt` with the URL of its keys and
  the keys fetched from there (D-219).
  """
  @type listed_auth :: :none | {:private_key_jwt, jwks_uri :: String.t(), jwks :: map()}

  @doc """
  The client of a recipient of the `ei` role (D-EI), `recipient` as `Ehos.EiRecipients.client/1`
  gives it with the public JWKs of its live keys.
  """
  @spec recipient(%{id: Ecto.UUID.t(), name: String.t(), pseudonym_generation: pos_integer()}, [
          map()
        ]) :: t()
  def recipient(%{id: id} = recipient, jwks) when is_list(jwks) do
    %__MODULE__{
      client_id: "recipient:" <> id,
      redirect_uri: nil,
      post_logout_redirect_uri: nil,
      jwks: %{"keys" => jwks},
      own: nil,
      resources: %{},
      grant_types: ["client_credentials"],
      kind: :recipient,
      recipient: recipient
    }
  end

  @doc """
  A client named as a person reads it: `<application> in <environment>`, or the terminal's own
  name.

      iex> Ehos.SignIn.Client.named("ledger/production")
      "ledger in production"
      iex> Ehos.SignIn.Client.named("ehosctl")
      "ehosctl"
  """
  @spec named(String.t()) :: String.t()
  def named(client_id), do: String.replace(client_id, "/", " in ", global: false)

  @doc "The `client_id` of the terminal's client (D-89)."
  @spec terminal_id() :: String.t()
  def terminal_id, do: Ehos.SignInSessions.terminal_client_id()

  @doc """
  The terminal's client (D-89), built into EHOS rather than derived from a deployment: it has no
  key, no fixed address, no application of its own and no list of resources.
  """
  @spec terminal() :: t()
  def terminal do
    %__MODULE__{
      client_id: terminal_id(),
      redirect_uri: nil,
      post_logout_redirect_uri: nil,
      jwks: %{"keys" => []},
      own: nil,
      resources: %{},
      kind: :terminal,
      on_computer: true,
      auth_method: :none
    }
  end

  @doc "Whether `client` is the terminal's (D-89)."
  @spec terminal?(t()) :: boolean()
  def terminal?(%__MODULE__{kind: kind}), do: kind == :terminal

  @doc "The `client_id` of the MCP Inspector's built-in client (D-214)."
  @spec inspector_id() :: String.t()
  def inspector_id, do: @inspector

  @doc """
  The MCP Inspector's client (D-214), built into EHOS as the terminal's is: an assistant's, public,
  with no key, no fixed address and no application of its own.
  """
  @spec inspector() :: t()
  def inspector do
    %__MODULE__{
      client_id: @inspector,
      redirect_uri: nil,
      post_logout_redirect_uri: nil,
      jwks: %{"keys" => []},
      own: nil,
      resources: %{},
      kind: :assistant,
      on_computer: true,
      auth_method: :none
    }
  end

  @doc """
  A listed client (D-214): an assistant's, named by the URL of its Client ID Metadata Document,
  returning to one of the `redirect_uris` its document lists, and a program on the person's
  computer when `on_computer`. Public with `auth` `:none`; with `{:private_key_jwt, jwks_uri,
  jwks}`, it proves itself with a key of `jwks`, fetched from `jwks_uri` (D-219).
  """
  @spec listed(String.t(), [String.t(), ...], boolean(), listed_auth()) :: t()
  def listed(url, [redirect_uri | others], on_computer, auth \\ :none) do
    {auth_method, jwks_uri, jwks} = listed_keys(auth)

    %__MODULE__{
      client_id: url,
      redirect_uri: redirect_uri,
      other_redirect_uris: others,
      post_logout_redirect_uri: nil,
      jwks: jwks,
      own: nil,
      resources: %{},
      kind: :assistant,
      on_computer: on_computer,
      auth_method: auth_method,
      jwks_uri: jwks_uri
    }
  end

  defp listed_keys(:none), do: {:none, nil, %{"keys" => []}}
  defp listed_keys({:private_key_jwt, jwks_uri, jwks}), do: {:private_key_jwt, jwks_uri, jwks}

  @doc """
  The ids of the built-in clients that sign in from a program on the person's computer: the
  terminal's (D-89) and `mcp-inspector` (D-214).
  """
  @spec loopback_ids() :: [String.t()]
  def loopback_ids, do: Ehos.SignInSessions.loopback_client_ids()

  @doc "Whether `client` is an AI assistant's (D-214)."
  @spec assistant?(t()) :: boolean()
  def assistant?(%__MODULE__{kind: kind}), do: kind == :assistant

  @doc """
  Whether `client` is refused in `environment` whatever the person holds there: `mcp-inspector` in
  a production environment, by its type (D-214, D-215), at authorization, token, exchange and view.
  """
  @spec refused_in?(t() | String.t(), Ehos.Environments.Environment.t()) :: boolean()
  def refused_in?(%__MODULE__{client_id: client_id}, environment),
    do: refused_in?(client_id, environment)

  def refused_in?(client_id, %Ehos.Environments.Environment{type: type})
      when is_binary(client_id),
      do: client_id == @inspector and type == :production

  @doc """
  Whether `client` signs in as a person's own program: the person enters their password for each
  sign-in, and the sign-in names no session at EHOS. The terminal's (D-89) and every assistant's
  (D-214). Each proves nothing at the token endpoint but the PKCE verifier, except a listed
  assistant's client whose document names `private_key_jwt`, which proves itself with its key
  too (D-219).
  """
  @spec public?(t()) :: boolean()
  def public?(%__MODULE__{kind: kind}), do: kind in [:terminal, :assistant]

  @doc """
  Whether `uri` is a redirect `client` may return to, when it returns to a loopback address: the
  terminal's at `/callback` (D-89), `mcp-inspector`'s at `/oauth/callback` (D-214).
  """
  @spec loopback_redirect?(t(), term()) :: boolean()
  def loopback_redirect?(%__MODULE__{kind: :terminal}, uri), do: loopback?(uri)

  def loopback_redirect?(%__MODULE__{client_id: @inspector}, uri),
    do: loopback?(uri, "/oauth/callback")

  def loopback_redirect?(%__MODULE__{kind: :assistant, on_computer: true} = client, uri),
    do: listed_loopback?(client, uri)

  def loopback_redirect?(%__MODULE__{}, _uri), do: false

  # RFC 8252 §7.3, D-214: a listed program on the person's computer returns to a loopback redirect
  # its document lists, on any port: both sides read by one parser, the port taken out, then
  # compared as strings.
  defp listed_loopback?(client, uri) do
    with true <- is_binary(uri),
         {:ok, %URI{scheme: "http", host: host, port: port} = parsed}
         when host in ["127.0.0.1", "::1"] and port in 1..65_535 <- URI.new(uri) do
      portless = without_port(parsed)
      client |> redirect_uris() |> Enum.any?(&(loopback_without_port(&1) == portless))
    else
      _not_loopback -> false
    end
  end

  defp loopback_without_port(listed) do
    case URI.new(listed) do
      {:ok, %URI{scheme: "http", host: host} = parsed} when host in ["127.0.0.1", "::1"] ->
        without_port(parsed)

      _not_loopback ->
        nil
    end
  end

  defp without_port(%URI{} = uri), do: URI.to_string(%URI{uri | port: nil})

  @doc """
  A sign-in's limits for `client`, or for a kind of client, in seconds: `absolute` from the person's sign-in at EHOS, and
  `idle`, how long a refresh token lives unused. For a workload's pages, the installation's
  (D-113: the chart's `governance.signIn`, configured as `:workload_limits`), by default twelve
  hours and one hour (D-66); seven days and three days for the terminal (D-89). For an assistant,
  the installation's (D-214: the chart's `governance.assistants.signIn`), by default seven days
  and one day; for `mcp-inspector`, at most one day of them.
  """
  @spec limits(t() | :workload | :terminal | :assistant) ::
          %{absolute: pos_integer(), idle: pos_integer()}
  def limits(%__MODULE__{client_id: @inspector, kind: :assistant}) do
    %{absolute: absolute, idle: idle} = limits(:assistant)
    absolute = min(absolute, @inspector_absolute)
    %{absolute: absolute, idle: min(idle, absolute)}
  end

  def limits(%__MODULE__{kind: kind}), do: limits(kind)
  def limits(:terminal), do: @terminal_limits
  def limits(:assistant), do: Settings.current().assistant_limits()

  def limits(:workload), do: Settings.current().workload_limits()

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map), which of EHOS's own containers the chart gives the governance server
  alone:

  - `workload_limits:` from `EHOS_SIGN_IN_ABSOLUTE` and `EHOS_SIGN_IN_IDLE` (D-113), or D-66's
    limits when neither is set;
  - `assistant_limits:` from `EHOS_ASSISTANT_SIGN_IN_ABSOLUTE` and `EHOS_ASSISTANT_SIGN_IN_IDLE`
    (D-214), at most seven days and one day, or those when neither is set;
  - `mcp_inspector:` whether `EHOS_MCP_INSPECTOR` is `true`, which turns the built-in
    `mcp-inspector` client on; `false` when it is not set;
  - `assistant_client_hosts:` the host names `EHOS_ASSISTANT_CLIENT_HOSTS` gives, separated by
    commas, on which an assistant's client may be listed; none when it is not set;
  - `mcp_server:` whether the MCP server runs (D-214), which `EHOS_MCP_SERVER` says from the
    chart's `mcp.enabled`; `true` when it is not set, as the chart's default.

  Raises `ArgumentError` when only one limit of a pair is set, or any value cannot be read, so the
  server stops rather than leave a default in force unnoticed.

      iex> Ehos.SignIn.Client.from_env!(%{})
      [workload_limits: %{absolute: 43_200, idle: 3_600}, assistant_limits: %{absolute: 604_800, idle: 86_400}, mcp_inspector: false, assistant_client_hosts: [], mcp_server: true]
      iex> Ehos.SignIn.Client.from_env!(%{"EHOS_SIGN_IN_ABSOLUTE" => "2592000", "EHOS_SIGN_IN_IDLE" => "86400", "EHOS_MCP_INSPECTOR" => "true", "EHOS_ASSISTANT_CLIENT_HOSTS" => "claude.ai,example.com", "EHOS_MCP_SERVER" => "false"})
      [workload_limits: %{absolute: 2_592_000, idle: 86_400}, assistant_limits: %{absolute: 604_800, idle: 86_400}, mcp_inspector: true, assistant_client_hosts: ["claude.ai", "example.com"], mcp_server: false]
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: keyword()
  def from_env!(env) do
    [
      workload_limits:
        limits_from_env!(env, "EHOS_SIGN_IN", @workload_limits, &workload_limits/2),
      assistant_limits:
        limits_from_env!(env, "EHOS_ASSISTANT_SIGN_IN", @assistant_limits, &assistant_limits/2),
      mcp_inspector: inspector_from_env!(env["EHOS_MCP_INSPECTOR"]),
      assistant_client_hosts: hosts_from_env!(env["EHOS_ASSISTANT_CLIENT_HOSTS"]),
      mcp_server: mcp_server_from_env!(env["EHOS_MCP_SERVER"])
    ]
  end

  defp mcp_server_from_env!(value) when value in [nil, "true"], do: true
  defp mcp_server_from_env!("false"), do: false

  defp mcp_server_from_env!(_value),
    do: raise(ArgumentError, "EHOS_MCP_SERVER is true or false")

  # D-125: names, never addresses or patterns, as the proxy admits them; the chart checks the same.
  defp hosts_from_env!(nil), do: []

  defp hosts_from_env!(value) do
    hosts = String.split(value, ",", trim: true)

    if Enum.all?(hosts, &host_name?/1),
      do: hosts,
      else:
        raise(ArgumentError, "EHOS_ASSISTANT_CLIENT_HOSTS lists host names, separated by commas")
  end

  defp host_name?(host),
    do: Regex.match?(~r/\A([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}\z/, host)

  defp inspector_from_env!(value) when value in [nil, "false"], do: false
  defp inspector_from_env!("true"), do: true

  defp inspector_from_env!(_value),
    do: raise(ArgumentError, "EHOS_MCP_INSPECTOR is true or false")

  # A pair of limits, `<prefix>_ABSOLUTE` and `<prefix>_IDLE`, both or neither, read by `read`.
  defp limits_from_env!(env, prefix, default, read) do
    {absolute, idle} = {prefix <> "_ABSOLUTE", prefix <> "_IDLE"}

    case {env[absolute], env[idle]} do
      {nil, nil} ->
        default

      {given_absolute, given_idle} when is_binary(given_absolute) and is_binary(given_idle) ->
        given_absolute |> read.(given_idle) |> limits!(absolute, idle)

      _one ->
        raise ArgumentError, "#{absolute} and #{idle} are set together or not at all"
    end
  end

  defp limits!({:ok, limits}, _absolute, _idle), do: limits

  defp limits!({:error, message}, absolute, idle),
    do: raise(ArgumentError, "#{absolute}, #{idle}: #{message}")

  @doc """
  An assistant's limits as the chart gives them (D-214), `EHOS_ASSISTANT_SIGN_IN_ABSOLUTE` and
  `EHOS_ASSISTANT_SIGN_IN_IDLE`: whole seconds, each at least a minute, `absolute` at most seven
  days and `idle` at most one day and at most `absolute`. An installation may lower them, never
  raise them.

      iex> Ehos.SignIn.Client.assistant_limits("259200", "43200")
      {:ok, %{absolute: 259_200, idle: 43_200}}
      iex> Ehos.SignIn.Client.assistant_limits("1209600", "86400")
      {:error, "the absolute limit must be whole seconds from 60 to 604800"}
  """
  @spec assistant_limits(String.t(), String.t()) ::
          {:ok, %{absolute: pos_integer(), idle: pos_integer()}} | {:error, String.t()}
  def assistant_limits(absolute, idle) do
    with {:ok, absolute} <- seconds(absolute, "absolute", @assistant_limits.absolute),
         {:ok, idle} <- seconds(idle, "idle", @assistant_limits.idle) do
      if idle <= absolute,
        do: {:ok, %{absolute: absolute, idle: idle}},
        else: {:error, "the idle limit is longer than the absolute one"}
    end
  end

  @doc """
  A workload's limits as the chart gives them (D-113), `EHOS_SIGN_IN_ABSOLUTE` and
  `EHOS_SIGN_IN_IDLE`: whole seconds, each at least a minute and at most 366 days, `idle` at most
  `absolute`. The error says what is wrong, for the governance plane to stop with.

      iex> Ehos.SignIn.Client.workload_limits("2592000", "1209600")
      {:ok, %{absolute: 2_592_000, idle: 1_209_600}}
      iex> Ehos.SignIn.Client.workload_limits("3600", "7200")
      {:error, "the idle limit is longer than the absolute one"}
  """
  @spec workload_limits(String.t(), String.t()) ::
          {:ok, %{absolute: pos_integer(), idle: pos_integer()}} | {:error, String.t()}
  def workload_limits(absolute, idle) do
    with {:ok, absolute} <- seconds(absolute, "absolute", @max_limit),
         {:ok, idle} <- seconds(idle, "idle", @max_limit) do
      if idle <= absolute,
        do: {:ok, %{absolute: absolute, idle: idle}},
        else: {:error, "the idle limit is longer than the absolute one"}
    end
  end

  defp seconds(text, which, max) do
    case Integer.parse(text) do
      {seconds, ""} when seconds >= @min_limit and seconds <= max ->
        {:ok, seconds}

      _other ->
        {:error, "the #{which} limit must be whole seconds from #{@min_limit} to #{max}"}
    end
  end

  @doc """
  Whether `uri` is a loopback redirect at `path` (D-89, RFC 8252 §7.3): `http` to the loopback
  address `127.0.0.1` or `[::1]`, any port, the path `path`, `/callback` for the terminal, and
  nothing else. Not
  `localhost`, which a resolver may send elsewhere (RFC 8252 §8.3).

      iex> Ehos.SignIn.Client.loopback?("http://127.0.0.1:53682/callback")
      true
      iex> Ehos.SignIn.Client.loopback?("http://[::1]:8080/callback")
      true
      iex> Ehos.SignIn.Client.loopback?("http://localhost:53682/callback")
      false
      iex> Ehos.SignIn.Client.loopback?("http://127.0.0.1:53682/callback?x=1")
      false
  """
  @spec loopback?(term(), String.t()) :: boolean()
  def loopback?(uri, path \\ "/callback")

  def loopback?(uri, path) when is_binary(uri) do
    Regex.match?(~r"\Ahttp://(127\.0\.0\.1|\[::1\]):([1-9][0-9]{0,4})(/[^?#]*)\z", uri) and
      URI.parse(uri).path == path and port(uri) in 1..65_535
  end

  def loopback?(_uri, _path), do: false

  defp port(uri), do: URI.parse(uri).port

  @doc "The grant types of a client that signs people in."
  @spec sign_in_grants() :: [String.t()]
  def sign_in_grants, do: @sign_in

  @doc "Whether the client signs people in: its deployment declares `sign_in` (D-69)."
  @spec signs_in?(t()) :: boolean()
  def signs_in?(%__MODULE__{grant_types: grant_types}), do: "authorization_code" in grant_types

  @doc "Every address a sign-in of `client` may return to: `redirect_uri` first, then the others."
  @spec redirect_uris(t()) :: [String.t()]
  def redirect_uris(%__MODULE__{redirect_uri: nil}), do: []

  def redirect_uris(%__MODULE__{redirect_uri: uri, other_redirect_uris: others}),
    do: [uri | others]

  @doc "Every address a sign-out of `client` may return to: `post_logout_redirect_uri` first."
  @spec post_logout_redirect_uris(t()) :: [String.t()]
  def post_logout_redirect_uris(%__MODULE__{post_logout_redirect_uri: nil}), do: []

  def post_logout_redirect_uris(%__MODULE__{post_logout_redirect_uri: uri} = client),
    do: [uri | client.other_post_logout_redirect_uris]

  @doc """
  Whether the client's workload calls EHOS's API as itself: it asks to read the people (D-81) or to
  send mail (D-140). What each call may do is decided at the call, by its agreement. A recipient
  of the `ei` role takes its own credential too, for the role alone (D-EI).
  """
  @spec calls_as_itself?(t()) :: boolean()
  def calls_as_itself?(%__MODULE__{grant_types: grant_types, workload: {_, _}}),
    do: "client_credentials" in grant_types

  def calls_as_itself?(%__MODULE__{kind: :recipient, recipient: %{}}), do: true

  def calls_as_itself?(%__MODULE__{}), do: false
end
