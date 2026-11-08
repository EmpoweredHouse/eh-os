defmodule Ehos.SignIn.Client do
  @moduledoc """
  A client of EHOS's provider: one workload in one environment that signs people in (D-64), as
  its manifest declares `sign_in` (D-69), or calls EHOS's API as itself, as it asks
  `needs.people: read` (D-81) or `needs.mail` (D-140), or both.

  - `client_id` is `<application>/<environment>` (`Ehos.Operator.Workload.client_id/1`);
  - `redirect_uri` is the address a sign-in returns to, `https://<the host the workload's pages
    are at>/auth/ehos/callback`, compared as an exact string: the address EHOS assigned the
    workload, or the domain mapped to it once that mapping is *Active* (D-155);
  - `post_logout_redirect_uri` is where a sign-out returns, derived from the same host;
  - `other_redirect_uris` and `other_post_logout_redirect_uris` are the addresses a sign-in and a
    sign-out may return to as well, while a mapping moves the workload between two hosts: the
    mapped domain's at *Switching* and while a removal rolls it back (D-155). Empty otherwise;
  - `jwks` holds the public key the client signs its assertions with (`private_key_jwt`);
  - `own` is the audience of the workload's own application, `<application>/<environment>`, or
    `nil` for a workload that is no application's;
  - `resources` maps each address a request may name as `resource` (RFC 8707) to the audience EHOS
    issues a credential for there: the client's own application, and the applications it may get
    credentials for (D-64, *Which applications a client may get credentials for*);
  - `grant_types` are those its deployment allows (D-81): `authorization_code` and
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
  """

  alias Ehos.SignIn.Settings

  @sign_in ["authorization_code", "refresh_token"]

  # D-66: a workload's sign-in's absolute and idle limits, in seconds, unless the installation sets
  # its own (D-113). D-89: the terminal's.
  @workload_limits %{absolute: 12 * 60 * 60, idle: 60 * 60}
  @terminal_limits %{absolute: 7 * 24 * 60 * 60, idle: 3 * 24 * 60 * 60}

  @enforce_keys [:client_id, :redirect_uri, :post_logout_redirect_uri, :jwks, :own, :resources]
  defstruct @enforce_keys ++
              [
                other_redirect_uris: [],
                other_post_logout_redirect_uris: [],
                grant_types: @sign_in,
                workload: nil,
                kind: :workload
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
          kind: :workload | :terminal
        }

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
      kind: :terminal
    }
  end

  @doc "Whether `client` is the terminal's (D-89)."
  @spec terminal?(t()) :: boolean()
  def terminal?(%__MODULE__{kind: kind}), do: kind == :terminal

  @doc """
  A sign-in's limits for `client`, or for a kind of client, in seconds: `absolute` from the person's sign-in at EHOS, and
  `idle`, how long a refresh token lives unused. For a workload's pages, the installation's
  (D-113: the chart's `governance.signIn`, configured as `:workload_limits`), by default twelve
  hours and one hour (D-66); seven days and three days for the terminal (D-89).
  """
  @spec limits(t() | :workload | :terminal) :: %{absolute: pos_integer(), idle: pos_integer()}
  def limits(%__MODULE__{kind: kind}), do: limits(kind)
  def limits(:terminal), do: @terminal_limits

  def limits(:workload), do: Settings.current().workload_limits()

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map): `workload_limits:` from `EHOS_SIGN_IN_ABSOLUTE` and
  `EHOS_SIGN_IN_IDLE` (D-113), which of EHOS's own containers the chart gives the governance
  server alone, or D-66's limits when neither is set.

  Raises `ArgumentError` when only one is set or either cannot be read, so the server stops rather
  than leave D-66's limits in force unnoticed.

      iex> Ehos.SignIn.Client.from_env!(%{})
      [workload_limits: %{absolute: 43_200, idle: 3_600}]
      iex> Ehos.SignIn.Client.from_env!(%{"EHOS_SIGN_IN_ABSOLUTE" => "2592000", "EHOS_SIGN_IN_IDLE" => "86400"})
      [workload_limits: %{absolute: 2_592_000, idle: 86_400}]
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: keyword()
  def from_env!(env) do
    case {env["EHOS_SIGN_IN_ABSOLUTE"], env["EHOS_SIGN_IN_IDLE"]} do
      {nil, nil} ->
        [workload_limits: @workload_limits]

      {absolute, idle} when is_binary(absolute) and is_binary(idle) ->
        [workload_limits: workload_limits!(absolute, idle)]

      _one ->
        raise ArgumentError,
              "EHOS_SIGN_IN_ABSOLUTE and EHOS_SIGN_IN_IDLE are set together or not at all"
    end
  end

  defp workload_limits!(absolute, idle) do
    case workload_limits(absolute, idle) do
      {:ok, limits} ->
        limits

      {:error, message} ->
        raise ArgumentError, "EHOS_SIGN_IN_ABSOLUTE, EHOS_SIGN_IN_IDLE: #{message}"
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
    with {:ok, absolute} <- seconds(absolute, "absolute"),
         {:ok, idle} <- seconds(idle, "idle") do
      if idle <= absolute,
        do: {:ok, %{absolute: absolute, idle: idle}},
        else: {:error, "the idle limit is longer than the absolute one"}
    end
  end

  @min_limit 60
  @max_limit 366 * 24 * 60 * 60

  defp seconds(text, which) do
    case Integer.parse(text) do
      {seconds, ""} when seconds >= @min_limit and seconds <= @max_limit ->
        {:ok, seconds}

      _other ->
        {:error, "the #{which} limit must be whole seconds from #{@min_limit} to #{@max_limit}"}
    end
  end

  @doc """
  Whether `uri` is a redirect the terminal may return to (D-89, RFC 8252 §7.3): `http` to the
  loopback address `127.0.0.1` or `[::1]`, any port, the path `/callback`, and nothing else. Not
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
  @spec loopback?(term()) :: boolean()
  def loopback?(uri) when is_binary(uri) do
    Regex.match?(~r"\Ahttp://(127\.0\.0\.1|\[::1\]):([1-9][0-9]{0,4})/callback\z", uri) and
      port(uri) in 1..65_535
  end

  def loopback?(_uri), do: false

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
  send mail (D-140). What each call may do is decided at the call, by its agreement.
  """
  @spec calls_as_itself?(t()) :: boolean()
  def calls_as_itself?(%__MODULE__{grant_types: grant_types, workload: {_, _}}),
    do: "client_credentials" in grant_types

  def calls_as_itself?(%__MODULE__{}), do: false
end
