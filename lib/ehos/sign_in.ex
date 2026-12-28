defmodule Ehos.SignIn do
  @moduledoc """
  Decides sign-ins as the OpenID Connect provider of the workloads EHOS deploys that sign people
  in (D-64): the decisions behind the endpoints, on the protocol core of `attesto`, whose stores
  are EHOS's tables.

  **The authorization endpoint.** `authorize/2` decides a request against the console's sign-in:

  - its client is one `Ehos.SignIn.Clients` knows, and its `redirect_uri` is one of that client's
    addresses, compared as an exact string; otherwise EHOS shows its own page and redirects
    nowhere;
  - the code flow only, with PKCE (`S256`), `state` and `nonce` required, the scope `openid` and,
    beside it, `email` and `profile`, any other ignored, the default response mode, and no
    request objects;
  - the **granted set** is the client's own application, the applications the request names as
    `resource` (RFC 8707), then every other application the client may get credentials for, its
    `resources`, whether or not the request names them; a `resource` outside them is
    `invalid_target`, recorded;
  - the person signs in at EHOS when nobody is signed in, when `prompt=login` asks it, and when the
    sign-in is past `max_age` or past the absolute limit from `auth_time`, the installation's,
    twelve hours unless it sets another, so a fresh code never extends a sign-in;
  - a person with no role in the client's own application or any the request names is refused,
    on EHOS's page, or sent back `access_denied` when the request asked `prompt=none`, and the
    refusal is recorded (FM-16, FM-21); otherwise a code is issued, recorded in the same
    transaction, and the response carries `iss` (RFC 9207).

  **The terminal** (D-89), `ehosctl`, differs in four ways: it returns to a loopback address on any
  port (`Ehos.SignIn.Client.loopback?/1`); it names no `resource`, since it names one at each
  renewal; the person must have entered their password for this very request, within the last five
  minutes, so `ehosctl login` always asks for it, its seven days run from then, and no page can get
  a code silently (`prompt=none` is refused, RFC 8252 §8.6); and any person not disabled may sign
  in, a role bound or not. Its code names no session at EHOS, so signing the browser out does
  not end the terminal's sign-in; signing the person's terminals out (`sign_out_terminals/1`)
  does, and refuses every code issued before it.

  **An assistant** (D-214) signs in as the terminal does, with a password typed for this very
  request. It is `mcp-inspector`, returning to its loopback address on any port, or a client the
  installation lists by the URL of its metadata document (`Ehos.SignIn.AssistantClients`),
  returning to one of the document's redirect URIs, compared as a string, or with any port for a
  client marked as a program on the computer. An unlisted URL is refused and recorded under one
  key, and a document that fails its checks refuses the sign-in and each refresh. Its scopes are
  `ehos.mcp.read` and `ehos.mcp.write`, write only beside read (`invalid_scope` otherwise), read
  when it names neither, and no `openid` is asked of it. The person consents on EHOS's page at
  every sign-in, to read, or to read and write when the request asked for write: the authorization
  endpoint answers `{:consent, …}` until the person has answered for this very request. Its one
  `resource` is the `mcp` role's address of one environment (D-215), production's when it names
  none, which the consent page names and the sign-in keeps; an address that names no environment
  is `invalid_target`, and `mcp-inspector` is refused for a production environment.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Clock,
      Ehos.Credentials,
      Ehos.DeploymentIdentities,
      Ehos.Deployments,
      Ehos.Domains,
      Ehos.EgressProxy,
      Ehos.EiRecipients,
      Ehos.Environments,
      Ehos.Grants,
      Ehos.Installation,
      Ehos.Mail,
      Ehos.Principals,
      Ehos.RateLimit,
      Ehos.Repo,
      Ehos.RoleBindings,
      Ehos.SignIn.Settings,
      Ehos.SignInSessions,
      Ehos.Workloads
    ],
    exports: [
      Agreement,
      Agreements,
      AssistantClient,
      AssistantClients,
      AssistantConnections,
      AssistantExchange,
      AssistantSignIns,
      Client,
      Clients,
      KnownAssistants,
      Pruner,
      Terminals
    ]

  alias Attesto.AuthorizationCode
  alias Attesto.AuthorizationRequest
  alias Attesto.EndSession
  alias Attesto.ResourceIndicator
  alias Ehos.Accounts
  alias Ehos.Accounts.{Factors, Person, Scope}
  alias Ehos.Applications
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Clock
  alias Ehos.Credentials
  alias Ehos.DeploymentIdentities.Exchange
  alias Ehos.Grants
  alias Ehos.Repo.Prune
  alias Ehos.SignInSessions
  alias Ehos.SignInSessions.EndedSession

  alias Ehos.SignIn.{
    AssistantClients,
    Client,
    Clients,
    CodeStore,
    Keystore,
    Settings,
    Token
  }

  # RFC 6749 §4.1.2 recommends at most ten minutes; a browser returns within seconds.
  @code_ttl_seconds 60
  # D-89: how long a log-in made for the terminal's request counts for it.
  @terminal_fresh_seconds 5 * 60
  # Longer than a rollout of the governance plane takes: a turned-off client's sign-in begun after
  # a node started is ended once it is this old (`end_turned_off_clients/1`).
  @rollout_seconds 60 * 60
  # What a refusal's row keeps of the resources a request named (D-46): a request can name many.
  @recorded_resources 8
  # D-80: the scopes EHOS grants. Any other a request names is ignored (OpenID Connect Core §3.1.2.1).
  @scopes ["openid", "email", "profile"]
  # D-214: an assistant's, read first; write needs read.
  @mcp_read "ehos.mcp.read"
  @mcp_write "ehos.mcp.write"
  @mcp_scopes [@mcp_read, @mcp_write]

  @typedoc "Why a request is refused on EHOS's own page, without redirecting."
  @type refusal :: :unknown_client | :invalid_redirect_uri | :no_role

  @typedoc """
  What the authorization endpoint does with a request:

  - `{:redirect, url}`: to the client's redirect URI, with a code or an error;
  - `{:sign_in, why}`: the person signs in at EHOS (`:required`) or again (`:again`), then the
    request is made again, without what that sign-in satisfied (`EhosWeb.SignInController`);
  - `{:consent, consent}`: EHOS's page asks the person what an assistant may do (D-214), then the
    request is made again with the answer;
  - `{:refused, refusal}`: EHOS's page says why, and nothing is redirected.
  """
  @type outcome ::
          {:redirect, String.t()}
          | {:sign_in, :required | :again}
          | {:consent, consent()}
          | {:refused, refusal()}

  @typedoc """
  What an assistant's consent page offers (D-214): its client, whether it is a program on the
  person's computer, whether the request asked for write as well as read, and the environment it reaches (D-215), by name, and by the id the answer
  counts for. The person answers `"read"`, `"write"` (read and write) or `"deny"`.
  """
  @type consent :: %{
          client_id: String.t(),
          on_computer?: boolean(),
          write?: boolean(),
          environment: String.t(),
          environment_id: Ecto.UUID.t()
        }

  @doc "attesto's configuration: EHOS's issuer, and its keys through `Ehos.SignIn.Keystore`."
  @spec attesto_config() :: Attesto.Config.t()
  def attesto_config do
    issuer = Credentials.issuer()

    Attesto.Config.new(
      issuer: issuer,
      audience: issuer,
      keystore: Keystore,
      principal_kinds: [Attesto.PrincipalKind.new("person", "person_")]
    )
  end

  @doc """
  A workload's sign-in's absolute limit, in seconds, from `auth_time`: the installation's, twelve
  hours unless it sets another (D-66, D-113). The terminal's is `Ehos.SignIn.Client.limits/1`'s
  (D-89).
  """
  @spec absolute_limit_seconds() :: pos_integer()
  def absolute_limit_seconds, do: Client.limits(:workload).absolute

  ## Discovery

  @doc """
  The OpenID Provider Metadata, for `GET /.well-known/openid-configuration` (D-64): what EHOS
  serves, and nothing it does not. `issuer` and `jwks_uri` come from the function
  `/.well-known/ehos-issuer` takes them from, so the two documents cannot disagree.

  `ehos_installation_name`, a field of EHOS's own (RFC 8414 §2 lets a server add one), is the name
  the chart gives the installation, when it gives one: `ehosctl login` reads it before the
  person signs in, and can keep a new installation under it (its `login.md` says when). The console shows the same name to
  anyone who opens its sign-in page; with no name from the chart, the console shows its host and
  this field is left out.
  """
  @spec discovery() :: map()
  def discovery do
    issuer = Credentials.issuer()
    {methods, algs} = Token.authentication()

    Credentials.published()
    |> Map.merge(%{
      "authorization_endpoint" => issuer <> "/oauth/authorize",
      "token_endpoint" => issuer <> Token.path(),
      "userinfo_endpoint" => issuer <> "/oauth/userinfo",
      "response_types_supported" => ["code"],
      "response_modes_supported" => ["query"],
      "grant_types_supported" => [
        "authorization_code",
        "refresh_token",
        "client_credentials",
        Exchange.grant_type()
      ],
      "subject_types_supported" => ["public"],
      # D-64: Ed25519 only; RFC 9864's name, as the JWKS and credentials say (D-66).
      "id_token_signing_alg_values_supported" => ["Ed25519"],
      "token_endpoint_auth_methods_supported" => methods,
      "token_endpoint_auth_signing_alg_values_supported" => algs,
      "scopes_supported" => @scopes ++ @mcp_scopes,
      "claims_supported" => ~w(sub iss aud exp iat auth_time nonce sid email email_verified name),
      "code_challenge_methods_supported" => ["S256"],
      "end_session_endpoint" => issuer <> "/oauth/end_session",
      # D-89: the terminal's refresh tokens, and only those, revoked by the terminal itself.
      "revocation_endpoint" => issuer <> "/oauth/revoke",
      "revocation_endpoint_auth_methods_supported" => ["none"],
      "authorization_response_iss_parameter_supported" => true,
      "request_parameter_supported" => false,
      "request_uri_parameter_supported" => false,
      "claims_parameter_supported" => false,
      # D-214: an assistant's client is the URL of its document, which the installation lists.
      "client_id_metadata_document_supported" => true
    })
    |> installation_name(Ehos.Installation.description())
  end

  defp installation_name(metadata, %{name: name}) when is_binary(name),
    do: Map.put(metadata, "ehos_installation_name", name)

  defp installation_name(metadata, _description), do: metadata

  ## The token endpoint

  @doc "Serves a token request (`Ehos.SignIn.Token`)."
  @spec token(map()) :: Token.response()
  defdelegate token(params), to: Token

  @doc "Serves a revocation request (`Ehos.SignIn.Token.revoke/1`, D-89)."
  @spec revoke(map()) :: Token.revocation()
  defdelegate revoke(params), to: Token

  ## The userinfo endpoint

  @doc """
  What the userinfo endpoint says of the holder of `access_token` (D-80): `sub`, and the claims of
  the scopes its sign-in was granted, read now: `email` and `email_verified` for `email`, `name`
  for `profile` when the person has one.

  The token must be a credential sign-in issued, naming its `client_id`, still valid for the
  audience it names, and that audience must be the client's own application: a credential the
  pages of another application obtained for this one (D-70) tells this one nothing it did not ask.
  """
  @spec userinfo(String.t() | nil) :: {:ok, map()} | :error
  def userinfo(access_token) when is_binary(access_token) do
    # The client is fetched, so one that no longer signs people in is refused, and its own
    # application compared with the credential's audience: several clients may share one.
    with {:ok, %{"aud" => audience, "client_id" => client_id}}
         when is_binary(audience) and is_binary(client_id) <- Joken.peek_claims(access_token),
         {:ok, claims} <- Credentials.verify(access_token, audience),
         {:ok, %Client{} = client} <- signing_in(client_id),
         ^audience <- userinfo_audience(client),
         %Person{} = person <- Ehos.Accounts.get_person(claims["sub"]),
         false <- Person.disabled?(person) do
      {:ok, Map.put(identity_claims(person, granted_scopes(claims["scope"])), "sub", person.id)}
    else
      _invalid -> :error
    end
  end

  def userinfo(_access_token), do: :error

  # D-89: the terminal has no application; its own credential is EHOS's API's.
  defp userinfo_audience(%Client{kind: :terminal}), do: Credentials.ehos_audience()
  defp userinfo_audience(%Client{own: own}), do: own

  @doc """
  The claims of who `person` is that `scopes` grant (D-80): `email` and `email_verified` for
  `email`, `name` for `profile` when they have one. The ID token and userinfo both answer these.
  """
  @spec identity_claims(Person.t(), [String.t()]) :: map()
  def identity_claims(%Person{} = person, scopes) do
    email =
      if "email" in scopes,
        do: %{"email" => person.email, "email_verified" => not is_nil(person.confirmed_at)},
        else: %{}

    name = if "profile" in scopes and person.name, do: %{"name" => person.name}, else: %{}
    Map.merge(email, name)
  end

  @doc "The scopes EHOS grants of those a request names, `openid` first (D-80)."
  @spec granted_scopes(term()) :: [String.t()]
  def granted_scopes(requested) when is_list(requested),
    do: Enum.filter(@scopes, &(&1 in requested))

  def granted_scopes(requested) when is_binary(requested),
    do: granted_scopes(String.split(requested, " ", trim: true))

  def granted_scopes(_requested), do: ["openid"]

  @doc """
  The scopes an assistant asks for of those a request names (D-214): `ehos.mcp.read`, and
  `ehos.mcp.write` beside it; read when it names neither. `:error` for write without read, which
  is `invalid_scope`. Any other scope is ignored.

      iex> Ehos.SignIn.assistant_scopes("openid ehos.mcp.write ehos.mcp.read")
      {:ok, ["ehos.mcp.read", "ehos.mcp.write"]}
      iex> Ehos.SignIn.assistant_scopes(nil)
      {:ok, ["ehos.mcp.read"]}
      iex> Ehos.SignIn.assistant_scopes("ehos.mcp.write")
      :error
  """
  @spec assistant_scopes(term()) :: {:ok, [String.t()]} | :error
  def assistant_scopes(requested) when is_binary(requested),
    do: assistant_scopes(String.split(requested, " ", trim: true))

  def assistant_scopes(requested) when is_list(requested) do
    case Enum.filter(@mcp_scopes, &(&1 in requested)) do
      [] -> {:ok, [@mcp_read]}
      [@mcp_write] -> :error
      scopes -> {:ok, scopes}
    end
  end

  def assistant_scopes(_requested), do: {:ok, [@mcp_read]}

  @doc """
  The scopes a sign-in of `client` keeps of `granted`: an assistant's `ehos.mcp.*` (D-214), any
  other client's `granted_scopes/1` (D-80).
  """
  @spec client_scopes(Client.t(), term()) :: [String.t()]
  def client_scopes(%Client{kind: :assistant}, granted) when is_list(granted),
    do: Enum.filter(@mcp_scopes, &(&1 in granted))

  def client_scopes(%Client{kind: :assistant} = client, granted) when is_binary(granted),
    do: client_scopes(client, String.split(granted, " ", trim: true))

  def client_scopes(%Client{kind: :assistant}, _granted), do: []
  def client_scopes(%Client{}, granted), do: granted_scopes(granted)

  ## Signing out

  @typedoc """
  What the end-session endpoint does with a request (OpenID Connect RP-Initiated Logout 1.0):

  - `{:sign_out, target}`: sign the browser's session at EHOS out, then go to `target`, the
    client's post-logout address with `state`, or `:no_redirect` for EHOS's own page;
  - `{:confirm, request}`: ask the person first, since nothing proves the request is theirs; the
    page posts `request` back to confirm;
  - `{:refused, reason}`: EHOS's page says why, and nothing is redirected.
  """
  @type end_session ::
          {:sign_out, String.t() | :no_redirect}
          | {:confirm, map()}
          | {:refused,
             :invalid_id_token_hint | :unknown_client | :invalid_post_logout_redirect_uri}

  @doc """
  Decides an end-session request for whoever `scope` says is signed in (D-64, *Signing out*).

  An `id_token_hint` must be an ID token EHOS issued, expired or not, never a credential; its
  `aud` names the client, and a `client_id` sent beside it must agree. A
  `post_logout_redirect_uri` is honoured only when it is exactly one of the client's derived ones.
  With a hint naming the person signed in, or with nobody signed in, the request is served at once;
  otherwise the person confirms, so that a page elsewhere cannot sign them out everywhere.
  """
  @spec end_session(map(), Scope.t() | nil, {String.t(), DateTime.t()} | nil) :: end_session()
  def end_session(params, scope, session) when is_map(params) do
    with {:ok, request} <- end_session_request(params),
         {:ok, target} <- post_logout_target(request) do
      person = signed_in(scope)

      cond do
        # Nobody signed in: there is nothing to end.
        is_nil(person) ->
          {:sign_out, target}

        # An ID token of this very sign-in: the person's own application asks.
        this_sign_in?(request, params["id_token_hint"], person, session) ->
          {:sign_out, target}

        true ->
          {:confirm, confirmation(request)}
      end
    else
      {:error, reason} -> {:refused, reason}
    end
  end

  @doc """
  Decides the confirmation the person gave on EHOS's page: the same request, its address checked
  again, without a hint, since the person themselves asked.
  """
  @spec confirm_end_session(map()) :: {:sign_out, String.t() | :no_redirect} | {:refused, atom()}
  def confirm_end_session(params) when is_map(params) do
    with {:ok, request} <- end_session_request(Map.delete(params, "id_token_hint")),
         {:ok, target} <- post_logout_target(request) do
      {:sign_out, target}
    else
      {:error, reason} -> {:refused, reason}
    end
  end

  @doc """
  Ends what the session `sid` signed in to through EHOS (D-64, *Signing out*): every client's
  refresh tokens of it, and its codes not yet exchanged, in one transaction. The session is kept
  as ended for as long as a sign-in can live, under a lock on it that a code exchange and a
  renewal share, so one under way when it ends is refused when it reaches its transaction.
  Signing out of the console, and anything that ends a console session, calls it.
  """
  @spec sign_out(String.t() | nil) :: :ok
  def sign_out(sid) when is_binary(sid), do: sign_out_all([sid])
  def sign_out(nil), do: :ok

  @doc """
  Ends the console session that `token` belongs to (D-64): what it signed in to through EHOS, as
  `sign_out/1` does, then every token it was reissued as, since a session is its sign-in id. A
  token of a session with no sign-in id is deleted alone. Returns the tokens of the sign-in it
  deleted, whose open pages the caller disconnects.
  """
  @spec end_console_session(binary()) :: {:ok, [Accounts.PersonToken.t()]}
  def end_console_session(token) when is_binary(token) do
    case Accounts.session_sign_in_sid(token) do
      nil ->
        :ok = Accounts.delete_person_session_token(token)
        {:ok, []}

      sid ->
        :ok = sign_out(sid)
        {:ok, Accounts.delete_session_tokens(sid)}
    end
  end

  @doc """
  `sign_out/1` for several sessions at once, as a password change or a disabling ends every one:
  `Ehos.SignInSessions.end_sessions/1`.
  """
  @spec sign_out_all([String.t()]) :: :ok
  defdelegate sign_out_all(sids), to: SignInSessions, as: :end_sessions

  @doc """
  Ends every terminal sign-in of the person `person_id` (D-89), which no session at EHOS names:
  `Ehos.Accounts.sign_out_terminals/1`, which marks the person.
  """
  @spec sign_out_terminals(Ecto.UUID.t()) :: :ok
  defdelegate sign_out_terminals(person_id), to: Accounts

  @doc """
  Takes the lock on the person's terminal sign-ins for the transaction: exclusive while they are
  signed out, shared while one is started (D-89).
  """
  @spec lock_terminals(Ecto.UUID.t(), :shared | :exclusive) :: :ok
  defdelegate lock_terminals(person_id, mode), to: SignInSessions

  @doc """
  Ends the sign-ins of the built-in clients the installation turned off (D-214): `mcp-inspector`'s
  while the chart does not turn it on, so a refresh token issued while it was on is revoked within
  a pass of `Ehos.SignIn.Pruner`. Its token requests are refused before then: a client turned off
  is unknown.

  A sign-in begun after `started_at`, when the node calling started, is ended only once it is an
  hour old: during the rollout that turns the client on, a node still running with it off would
  otherwise end the sign-ins a newer node makes. A sign-in begun on a node with it on while the
  rollout that turns it off ran is refused by every node with it off, and ended an hour after it
  began, so that turning the client on again does not bring it back.
  """
  @spec end_turned_off_clients(DateTime.t()) :: :ok
  def end_turned_off_clients(%DateTime{} = started_at) do
    a_rollout_ago = DateTime.add(Clock.current().utc_now(), -@rollout_seconds)
    cutoff = Enum.max([started_at, a_rollout_ago], DateTime)

    if Settings.current().mcp_inspector?(),
      do: :ok,
      else: SignInSessions.end_client(Client.inspector_id(), begun_before: cutoff)
  end

  @doc """
  Forgets the sessions that ended longer ago than a sign-in can live, rows another holds left be.
  `Ehos.SignIn.Pruner` calls it on a schedule.
  """
  @spec prune_ended_sessions() :: :ok
  def prune_ended_sessions do
    cutoff = Clock.unix_now() - absolute_limit_seconds()
    _deleted = Prune.delete_before(EndedSession, :ended_at, cutoff)
    :ok
  end

  @doc """
  Whether the session `sid` has ended, asked inside the transaction that would issue something for
  it: `Ehos.SignInSessions.session_ended?/1`.
  """
  @spec session_ended?(String.t() | nil) :: boolean()
  defdelegate session_ended?(sid), to: SignInSessions

  defp end_session_request(params) do
    with {:ok, request} <-
           EndSession.parse(
             attesto_config(),
             Map.take(params, ~w(id_token_hint client_id post_logout_redirect_uri state))
           ),
         :ok <- an_id_token(params["id_token_hint"]) do
      {:ok, request}
    else
      {:error, :client_id_mismatch} -> {:error, :invalid_id_token_hint}
      {:error, reason} -> {:error, reason}
    end
  end

  # An ID token of this very sign-in: its person, this browser's session, and issued since the
  # person last signed in to it, so an old one, copied from a log, does not skip the confirmation.
  defp this_sign_in?(request, hint, person, {sid, %DateTime{} = authenticated_at}) do
    with true <- request.subject == person.id and request.sid == sid,
         {:ok, %{"auth_time" => auth_time}} when is_integer(auth_time) <- Joken.peek_claims(hint) do
      auth_time >= DateTime.to_unix(authenticated_at)
    else
      _other -> false
    end
  end

  defp this_sign_in?(_request, _hint, _person, _session), do: false

  # An ID token and a credential share a key, an issuer and, in the usual case, an audience; what
  # tells them apart is their claims. A credential, carrying `cap` or `client_id`, is no hint.
  defp an_id_token(hint) when is_binary(hint) and hint != "" do
    case Joken.peek_claims(hint) do
      {:ok, claims} when not is_map_key(claims, "cap") and not is_map_key(claims, "client_id") ->
        :ok

      _credential ->
        {:error, :invalid_id_token_hint}
    end
  end

  defp an_id_token(_none), do: :ok

  defp post_logout_target(%EndSession{client_id: nil, post_logout_redirect_uri: nil} = request),
    do: EndSession.confirm_redirect(request, [])

  defp post_logout_target(%EndSession{client_id: nil}),
    do: {:error, :invalid_post_logout_redirect_uri}

  defp post_logout_target(%EndSession{client_id: client_id} = request) do
    case signing_in(client_id) do
      {:ok, %Client{} = client} ->
        EndSession.confirm_redirect(request, Client.post_logout_redirect_uris(client))

      # A client gone since its ID token was issued may still sign the person out, to EHOS's page.
      :error when is_nil(request.post_logout_redirect_uri) ->
        {:ok, :no_redirect}

      :error ->
        {:error, :unknown_client}
    end
  end

  defp confirmation(request) do
    %{
      "client_id" => request.client_id,
      "post_logout_redirect_uri" => request.post_logout_redirect_uri,
      "state" => request.state
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  # The client `client_id` names, if it signs people in (D-69, D-81).
  defp signing_in(client_id) do
    case Clients.fetch(client_id) do
      {:ok, %Client{} = client} -> if Client.signs_in?(client), do: {:ok, client}, else: :error
      :error -> :error
    end
  end

  @doc """
  The application a client signs people in to, as the pages of its sign-in name it to a person
  (#830): where its pages are (`address`, the client's own post-logout address, never one a
  request names), and who gave `person` a role there through an application before
  (`Ehos.Grants.last_granted_by/3`), whom they can ask again. `nil` for a client EHOS does not
  serve.
  """
  @spec application_of(term(), Person.t() | nil) ::
          %{address: String.t() | nil, granted_by: Person.t() | nil} | nil
  def application_of(client_id, person) do
    case signing_in(client_id) do
      {:ok, %Client{} = client} ->
        %{address: client.post_logout_redirect_uri, granted_by: granted_by(client, person)}

      :error ->
        nil
    end
  end

  defp granted_by(%Client{own: own}, %Person{} = person) when is_binary(own) do
    case Credentials.audience_target(own) do
      {:ok, {%Applications.Application{} = application, environment}} ->
        Grants.last_granted_by(person, application.id, environment.id)

      _none ->
        nil
    end
  end

  defp granted_by(_client, _person), do: nil

  ## The authorization endpoint

  @doc """
  Decides an authorization request, `params` as the query or form sent them, for whoever `scope`
  says is signed in at EHOS.
  """
  @spec authorize(map(), Scope.t() | nil, String.t() | nil, map() | nil) :: outcome()
  def authorize(params, scope, sid, signed_in_for \\ nil) when is_map(params) do
    with {:ok, client} <- known_client(scope, params),
         {:ok, request} <- validate(client, params),
         :ok <- supported(client, request),
         {:ok, sets} <- granted_set(scope, client, request) do
      decide(scope, client, request, sets, {sid, signed_in_for})
    end
  end

  defp known_client(scope, params) do
    # D-81: a client that only reads the people signs nobody in, and is no client here.
    case signing_in(params["client_id"]) do
      {:ok, %Client{} = client} ->
        {:ok, client}

      :error ->
        _recorded = record_unknown(scope, params["client_id"])
        {:refused, :unknown_client}
    end
  end

  # D-214, D-145: a sign-in from a URL not listed is recorded under one key, whatever the URL, cut
  # short; one from a listed URL whose document is refused, under the client's key. Any other
  # unknown client is not recorded.
  defp record_unknown(scope, client_id) do
    cond do
      not AssistantClients.url?(client_id) ->
        false

      not AssistantClients.listed?(client_id) ->
        Audit.recordable_refusal_against?(["unlisted_client"], "sign_in.authorize", :decision) and
          refused_client(scope, :unlisted_client, client_id)

      true ->
        Audit.recordable_refusal_against?(
          ["client:#{client_id}"],
          "sign_in.authorize",
          :decision
        ) and refused_client(scope, :client_document, client_id)
    end
  end

  defp refused_client(scope, reason, client_id),
    do:
      Audit.refused(scope, "sign_in.authorize", reason,
        details: %{"client_id" => Audit.given(client_id)}
      )

  # D-66: PKCE is asked of every client. Only a conformance build, compiled with `conformance:
  # true`, lets the clients its configuration names omit it, for the OpenID Foundation's suite: a
  # release is compiled with the first branch alone, and runtime configuration cannot change it.
  if Application.compile_env(:ehos, [__MODULE__, :conformance], false) do
    @pkce_optional Application.compile_env!(:ehos, [__MODULE__, :pkce_optional])
    defp require_pkce?(%Client{client_id: id}, refused?),
      do: not refused? and id not in @pkce_optional
  else
    defp require_pkce?(%Client{}, refused?), do: not refused?
  end

  # Request objects are refused by name here, once the redirect URI is trusted, so attesto is not
  # asked to verify one (OpenID Connect Core §6.1 names their errors). A request carrying one is
  # not asked for PKCE or nonce first, which it may carry inside the object; attesto may still
  # refuse it for something else, such as its response type. Either way it is refused in this same
  # function, so no request is let through without PKCE or nonce.
  defp validate(client, params) do
    request_object = request_object(params)
    refused_anyway? = request_object != nil

    params
    |> Map.drop(["request", "request_uri"])
    |> AuthorizationRequest.validate(
      registered_redirect_uris: registered_redirect_uris(client, params),
      require_pkce: require_pkce?(client, refused_anyway?),
      # D-214: an assistant is an OAuth client, not an OpenID Connect one.
      require_nonce: not refused_anyway? and not Client.assistant?(client)
    )
    |> case do
      {:ok, request} when refused_anyway? ->
        {error, description} = request_object
        refuse(request, error, description)

      {:ok, request} ->
        {:ok, request}

      {:error, {:direct, _reason}} ->
        {:refused, :invalid_redirect_uri}

      {:error, {:redirect, error}} ->
        {:redirect,
         error_url(error.redirect_uri, error.error, error.error_description, error.state)}
    end
  end

  # D-89, D-214: the terminal, `mcp-inspector` and a listed program on the person's computer
  # return to the loopback address they name, on any port, at their own path, when it is one; a
  # workload's pages to their address, and to its mapped domain's while a mapping moves (D-155); a
  # listed assistant's client to a redirect URI its document lists, compared as a string.
  defp registered_redirect_uris(%Client{} = client, params) do
    if Client.public?(client) and Client.loopback_redirect?(client, params["redirect_uri"]),
      do: [params["redirect_uri"]],
      else: Client.redirect_uris(client)
  end

  defp request_object(%{"request" => _object}),
    do: {"request_not_supported", "request objects are not supported"}

  defp request_object(%{"request_uri" => _uri}),
    do: {"request_uri_not_supported", "request_uri is not supported"}

  defp request_object(_params), do: nil

  # What attesto accepts and EHOS does not offer (D-64): response modes other than the query, a
  # request without `openid`, and a request without `state`. And `prompt=none` with anything else,
  # which OpenID Connect Core §3.1.2.1 refuses. `consent` and `select_account` ask nothing of
  # EHOS: one person per session, and only an assistant is asked to consent, at every sign-in.
  # D-214: an assistant asks for no `openid`, and for write only beside read.
  defp supported(client, request) do
    cond do
      request.response_mode not in [nil, "query"] ->
        refuse(request, "invalid_request", "the one response mode is query")

      description = scope_refused(client, request.scope) ->
        refuse(request, "invalid_scope", description)

      request.state in [nil, ""] ->
        refuse(request, "invalid_request", "state is required")

      "none" in request.prompt and request.prompt != ["none"] ->
        refuse(request, "invalid_request", "prompt=none stands alone")

      true ->
        :ok
    end
  end

  defp scope_refused(%Client{kind: :assistant}, scope) do
    if assistant_scopes(scope) == :error, do: "ehos.mcp.write needs ehos.mcp.read"
  end

  defp scope_refused(_client, scope), do: if("openid" not in scope, do: "openid is required")

  # As audiences, the sign-in's requested set and its granted set. Requested (D-64): the client's
  # own application and each application the request names, in that order; the person needs a
  # role in one of them. Granted (D-88): those, then every other application the client may get
  # credentials for, sorted, named or not, which later token requests may name. A name outside
  # them is refused and recorded.
  # D-214, D-215: an assistant's one audience is the `mcp` role's address of one environment,
  # production's when it names none, kept in its one form, with the environment it names;
  # `mcp-inspector` reaches no production environment.
  defp granted_set(scope, %Client{kind: :assistant} = client, request) do
    with {:ok, target} <- one_target(request.resource),
         {:ok, address, environment} <- Credentials.assistant_environment_at(target),
         false <- Client.refused_in?(client, environment) do
      {:ok, {[address], [address], environment}}
    else
      true -> refuse_production(scope, client, request)
      :error -> refuse_target(scope, client, request)
    end
  end

  defp granted_set(scope, client, request) do
    case ResourceIndicator.authorize(request.resource, Map.keys(client.resources)) do
      {:ok, addresses} ->
        named = Enum.map(addresses, &Map.fetch!(client.resources, &1))
        requested = Enum.uniq(List.wrap(client.own) ++ named)
        agreed = client.resources |> Map.values() |> Enum.sort()
        {:ok, {Enum.uniq(requested ++ agreed), requested}}

      {:error, :invalid_target} ->
        refuse_target(scope, client, request)
    end
  end

  # D-215: the root when a request names none; one target, however many times it names it. Read
  # without the database, before anyone signs in, so the environment is looked up once.
  defp one_target([]), do: {:ok, :root}

  defp one_target(addresses) do
    case addresses |> Enum.map(&Credentials.assistant_target/1) |> Enum.uniq() do
      [{:ok, target}] -> {:ok, target}
      _another -> :error
    end
  end

  # Asked before anyone signs in, so recorded within D-145's bound for the client.
  defp refuse_production(scope, client, request) do
    _recorded =
      Audit.recordable_refusal_against?(
        ["client:#{client.client_id}"],
        "sign_in.authorize",
        :decision
      ) and
        Audit.refused(scope, "sign_in.authorize", :production,
          details: %{"client_id" => client.client_id}
        )

    refuse(request, "invalid_target", "#{client.client_id} reaches no production environment")
  end

  # Asked before anyone signs in too, so recorded within D-145's bound for the client, as
  # refuse_production/3 is: by client, not by address, which the request chooses, and under a key
  # of its own, so a flood of addresses no client may reach leaves its refusals for production
  # recorded.
  defp refuse_target(scope, client, request) do
    _recorded =
      Audit.recordable_refusal_against?(
        ["client:#{client.client_id}:target"],
        "sign_in.authorize",
        :decision
      ) and
        Audit.refused(
          scope,
          "sign_in.authorize",
          :invalid_target,
          [
            details: %{
              "client_id" => client.client_id,
              "resource" =>
                request.resource |> Enum.take(@recorded_resources) |> Enum.map(&Audit.given/1),
              "resource_count" => length(request.resource)
            }
          ] ++ client_scope(client)
        )

    refuse(request, "invalid_target", "a resource this client may not get credentials for")
  end

  # D-89: the terminal is given a code only for a log-in made for this request, minutes ago, and
  # never without showing a page.
  defp decide(
         scope,
         %Client{kind: :terminal} = client,
         request,
         {granted, requested},
         {sid, signed_in_for}
       ) do
    cond do
      "none" in request.prompt ->
        refuse(request, "login_required", "the terminal signs in with a password")

      # Not "again": the console's own sign-in may be a minute old; the terminal asks its own.
      is_nil(signed_in(scope)) or not signed_in_for?(client, signed_in_for) ->
        {:sign_in, :required}

      true ->
        issue_code(
          scope,
          signed_in(scope),
          client,
          request,
          {granted, sid, nil, signed_in_us(signed_in_for)},
          requested,
          false
        )
    end
  end

  # D-214: an assistant, as the terminal, then the person's consent for this very request, asked
  # at every sign-in: read, or read and write when the request asked for write, or nothing.
  defp decide(
         scope,
         %Client{kind: :assistant} = client,
         request,
         {granted, requested, environment},
         {sid, signed_in_for}
       ) do
    {:ok, asked} = assistant_scopes(request.scope)

    cond do
      "none" in request.prompt ->
        refuse(request, "login_required", "an assistant signs in with a password")

      is_nil(signed_in(scope)) or not signed_in_for?(client, signed_in_for) ->
        {:sign_in, :required}

      true ->
        answered(
          scope,
          client,
          request,
          {granted, requested, sid, environment, signed_in_us(signed_in_for)},
          {asked, consented_in(asked, signed_in_for, environment)}
        )
    end
  end

  defp decide(scope, client, request, {granted, requested}, {sid, _signed_in_for}) do
    now = Clock.unix_now()
    person = signed_in(scope)
    none? = "none" in request.prompt

    cond do
      # A session whose token is gone since the request began, or names no sid, is no session.
      is_nil(person) or is_nil(sid) or "login" in request.prompt ->
        if none?,
          do: refuse(request, "login_required", "nobody is signed in"),
          else: {:sign_in, :required}

      past_limit?(person, request.max_age, now) ->
        if none?, do: refuse(request, "login_required", "sign in again"), else: {:sign_in, :again}

      true ->
        issue_code(scope, person, client, request, {granted, sid, nil, nil}, requested, none?)
    end
  end

  defp answered(
         _scope,
         client,
         _request,
         {_granted, _requested, _sid, environment, _signed_in_us},
         {asked, nil}
       ),
       do:
         {:consent,
          %{
            client_id: client.client_id,
            on_computer?: client.on_computer,
            write?: @mcp_write in asked,
            environment: environment.name,
            environment_id: environment.id
          }}

  defp answered(_scope, _client, request, _grant, {_asked, []}),
    do: refuse(request, "access_denied", "the person did not consent")

  defp answered(
         scope,
         client,
         request,
         {granted, requested, sid, environment, signed_in_us},
         {_asked, scopes}
       ) do
    issue_code(
      scope,
      signed_in(scope),
      client,
      %{request | scope: scopes},
      {granted, sid, environment.id, signed_in_us},
      requested,
      false
    )
  end

  defp signed_in(%Scope{person: %Person{disabled_at: nil} = person}), do: person
  defp signed_in(_scope), do: nil

  defp signed_in_for?(%Client{client_id: client_id}, %{"client_id" => client_id, "at" => at})
       when is_integer(at),
       do: Clock.unix_now() - at <= @terminal_fresh_seconds

  defp signed_in_for?(_client, _signed_in_for), do: false

  # A mark written before it carried microseconds counts as made at the start of its second: one
  # made in the second of a signing-out counts as before it, and the person types the password again.
  defp signed_in_us(%{"at_us" => at_us}) when is_integer(at_us), do: at_us
  defp signed_in_us(%{"at" => at}) when is_integer(at), do: at * 1_000_000
  defp signed_in_us(_signed_in_for), do: nil

  # D-215: an answer counts only for the environment its page named; for one created again under
  # its name meanwhile, the person is asked again.
  defp consented_in(asked, %{"environment" => id} = signed_in_for, %{id: id}),
    do: consented(asked, signed_in_for["consent"])

  defp consented_in(_asked, _signed_in_for, _environment), do: nil

  # The scopes the person's answer grants, never more than the request asked: read, or what it
  # asked when they consented to write; none when they refused; nil when they have not answered.
  defp consented(_asked, "read"), do: [@mcp_read]
  defp consented(asked, "write"), do: asked
  defp consented(_asked, "deny"), do: []
  defp consented(_asked, _none), do: nil

  # D-64: the absolute limit runs from the person's sign-in at EHOS, whatever the client asks;
  # `max_age` can only shorten it.
  # A session that does not say when its person signed in is past every limit.
  defp past_limit?(person, max_age, now) do
    case auth_time(person) do
      nil ->
        true

      auth_time ->
        age = now - auth_time
        age >= absolute_limit_seconds() or (is_integer(max_age) and age > max_age)
    end
  end

  # A person read from a session carries its factors; one read otherwise counts as one factor.
  defp factors(%Person{factors: %Factors{} = factors}), do: factors
  defp factors(_person), do: Factors.before_recorded()

  # A session token keeps the time its person signed in, through every reissue: that is auth_time.
  defp auth_time(%Person{authenticated_at: %DateTime{} = at}), do: DateTime.to_unix(at)
  defp auth_time(_person), do: nil

  # D-64, D-47: who may sign in is decided under the lock every change to role bindings holds,
  # shared with other sign-ins, so a binding removed meanwhile cannot still yield a code; the code
  # and the allowed row commit together. Nothing encloses this transaction, so a refusal's row is
  # kept after it rolls back.
  defp issue_code(
         scope,
         person,
         client,
         request,
         {granted, _sid, _environment, _signed_in_us} = grant,
         requested,
         none?
       ) do
    own = resolve_own(client)

    about = [
      subject_id: person.id,
      details:
        Map.merge(
          %{"client_id" => client.client_id, "granted" => granted},
          about(client, request)
        )
    ]

    result =
      Audit.decide(scope, "sign_in.authorize", about ++ record_scope(own), fn ->
        :ok = Authority.lock_bindings(:shared)
        code_for(person, client, request, grant, requested, own)
      end)

    case result do
      {:ok, code} ->
        {:redirect,
         append(request.redirect_uri, code: code, state: request.state, iss: Credentials.issuer())}

      # OpenID Connect Core §3.1.2.6: a request that may show nothing is answered, not shown a page.
      {:error, :no_role} when none? ->
        refuse(request, "access_denied", "no role in any application of the request")

      {:error, :no_role} ->
        {:refused, :no_role}

      # D-131: the terminal is told, at its own address, that this account may not use it.
      {:error, :missing_capability} ->
        refuse(request, "access_denied", "this account may not use EHOS's console or terminal")

      # D-89: the terminal's browser session ended while the code was decided.
      {:error, :session_ended} ->
        {:sign_in, :required}

      # attesto keeps a code's context only as portable JSON. EhosWeb.StorableText refuses U+0000
      # before it reaches here; anything else attesto refuses is answered, not raised.
      {:error, _unkept} ->
        refuse(request, "invalid_request", "the request cannot be kept")
    end
  end

  # D-214: an assistant's sign-in is recorded with the scopes the person consented to, and as a
  # loopback one when it is a program on the person's computer, whose code any program there can
  # catch.
  defp about(%Client{kind: :assistant} = client, request),
    do: %{"scope" => Enum.join(request.scope, " "), "loopback" => client.on_computer}

  defp about(_client, _request), do: %{}

  defp code_for(
         person,
         client,
         request,
         {_granted, sid, _environment, signed_in_us} = grant,
         requested,
         own
       ) do
    with :ok <- session_holds(client, person, sid, signed_in_us),
         :ok <- allowed_to_sign_in(person, client, requested, own),
         {:ok, code} <-
           AuthorizationCode.issue(
             CodeStore,
             code_context(person, client, request, grant, requested),
             ttl: @code_ttl_seconds,
             now: Clock.unix_now()
           ) do
      {:ok, code, []}
    end
  end

  # D-89: a terminal's code is issued under the lock signing a person's terminals out holds
  # exclusively, and only while the browser session asking still exists. A password change ends
  # that session under the same lock, so a request already under way either commits its code first,
  # which the change then spends, or finds the session gone and signs the person in again.
  # D-214: an assistant's, as the terminal's. Under the same lock, a password typed for the request
  # no later than the person's terminals were last signed out counts no more: a people manager's
  # signing-out leaves the browser session, and so its mark, in place. A password set signs the
  # terminals out before the log-in writes its mark, so that mark is later.
  defp session_holds(%Client{kind: kind}, person, sid, signed_in_us)
       when kind in [:terminal, :assistant] do
    :ok = lock_terminals(person.id, :shared)

    if Accounts.session_exists?(sid) and not signed_out_since?(person.id, signed_in_us),
      do: :ok,
      else: {:error, :session_ended}
  end

  defp session_holds(_client, _person, _sid, _signed_in_us), do: :ok

  defp signed_out_since?(_person_id, signed_in_us) when not is_integer(signed_in_us), do: true

  defp signed_out_since?(person_id, signed_in_us) do
    case Accounts.get_person(person_id) do
      %Person{terminals_signed_out_at: nil} -> false
      %Person{terminals_signed_out_at: at} -> signed_in_us <= DateTime.to_unix(at, :microsecond)
      nil -> true
    end
  end

  # D-89: any person not disabled signs in to the terminal; its credentials are decided at each
  # renewal. A workload's pages need a role in its own application or one the request names
  # (D-64): a role only in an application D-88 added to the granted set could give the client
  # nothing of its own.
  # D-131: anyone who may open the console, which a person a process brought in may not; decided
  # under the bindings' lock, as every sign-in is, and recorded as the console records it.
  # D-214: an assistant, as the terminal: its credentials are decided at the role's exchange.
  defp allowed_to_sign_in(person, %Client{kind: kind}, _requested, _own)
       when kind in [:terminal, :assistant] do
    if Authority.console?(person),
      do: :ok,
      else: {:error, :missing_capability, capability: "ehos.console.use"}
  end

  # Each audience is resolved only when `Enum.any?/2` reaches it; the client's own as it was
  # resolved for the record (#121).
  defp allowed_to_sign_in(person, _client, requested, own) do
    if Enum.any?(requested, &capable?(person, &1, own)), do: :ok, else: {:error, :no_role}
  end

  # `sid` names the browser's session at EHOS, so that signing out of it revokes what it signed in
  # to (D-64, *Signing out*). The terminal's and an assistant's name none: their sign-ins are their
  # own (D-89, D-214).
  # D-215: an assistant's names the environment it was consented for, by id, which every token it
  # yields must still find under its address.
  defp code_context(
         person,
         client,
         request,
         {granted, sid, environment, _signed_in_us},
         requested
       ) do
    %{
      client_id: client.client_id,
      redirect_uri: request.redirect_uri,
      code_challenge: request.code_challenge,
      code_challenge_method: request.code_challenge_method,
      subject: person.id,
      # D-80: only the scopes EHOS grants are kept, so a code and its refresh tokens carry no other;
      # D-214: an assistant's, those the person consented to.
      scope: client_scopes(client, request.scope),
      resource: request.resource,
      claims:
        %{
          "nonce" => request.nonce,
          "auth_time" => auth_time(person),
          "granted" => granted,
          # D-88: what the code exchange may fall back to when it names no application.
          "requested" => requested,
          "sid" => if(Client.public?(client), do: nil, else: sid),
          # D-89: when the code was issued, to the microsecond, against which a signing-out of the
          # person's terminals is compared.
          "issued_us" => DateTime.to_unix(Clock.current().utc_now(), :microsecond),
          # D-257: how the person signed in to the session the code is issued from.
          "factors" => Factors.to_claims(factors(person))
        }
        |> maybe_put("environment", environment)
    }
  end

  # A decision about a client is recorded in its own application's scope, so that whoever reads
  # that application's record sees it (D-39).
  defp client_scope(client), do: client |> resolve_own() |> record_scope()

  # The client's own audience with what it names, looked up once per decision (#121). It is looked
  # up before the bindings lock, as the record's scope always was: an application keeps its name,
  # and an environment is not removed while a binding names it, so a target found here can only
  # hold fewer bindings once the lock is taken, and the decision under the lock reads them by id.
  defp resolve_own(%Client{own: nil}), do: nil
  defp resolve_own(%Client{own: own}), do: {own, Credentials.audience_target(own)}

  defp record_scope({_own, {:ok, target}}), do: [scope: Credentials.audience_scope(target)]

  defp record_scope(_own), do: []

  defp capable?(person, audience, {audience, {:ok, target}}),
    do: Credentials.capable_at?(person, target)

  defp capable?(_person, audience, {audience, :error}), do: false
  defp capable?(person, audience, _own), do: Credentials.capable?(person, audience)

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  ## Responses

  defp refuse(request, error, description),
    do: {:redirect, error_url(request.redirect_uri, error, description, request.state)}

  # RFC 9207: every authorization response names the issuer, an error's as well.
  defp error_url(redirect_uri, error, description, state) do
    append(redirect_uri,
      error: error,
      error_description: description_characters(description),
      state: state,
      iss: Credentials.issuer()
    )
  end

  # RFC 6749 §4.1.2.1: error_description holds only %x20-21 / %x23-5B / %x5D-7E.
  defp description_characters(description),
    do:
      for(<<c <- description>>, c in 0x20..0x21 or c in 0x23..0x5B or c in 0x5D..0x7E,
        into: "",
        do: <<c>>
      )

  defp append(uri, params) do
    query = params |> Enum.reject(fn {_key, value} -> is_nil(value) end) |> URI.encode_query()
    separator = if String.contains?(uri, "?"), do: "&", else: "?"
    uri <> separator <> query
  end
end
