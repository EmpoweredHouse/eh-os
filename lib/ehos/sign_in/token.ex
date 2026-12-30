defmodule Ehos.SignIn.Token do
  @moduledoc """
  Answers the token endpoint of sign-in (D-64, D-66), on attesto's core.

  **The client.** It proves itself with `private_key_jwt` only (RFC 7523): an assertion signed by
  the key its deployment names, for EHOS's issuer or its token endpoint, living at most five
  minutes, and accepted once: its `jti` is kept in `sign_in_client_assertions`, on every replica.
  Anything else is `invalid_client`. A workload's key is Ed25519; a listed assistant's client
  that proves itself so may sign with Ed25519 or `RS256` over a key of 2048 bits or more, from the
  keys its document names (D-219). The type of the key decides the algorithm.

  **What it returns.** Each request returns one credential, `Ehos.Credentials`', for one
  application: the one its `resource` names, which must be in the sign-in's granted set, or,
  naming none, the client's own. At the code exchange, naming none, a person with no role in the
  client's own application gets one for the first application the authorization request named,
  in its order, where they hold one, never one that is in the granted set only as one of the
  client's `resources`. The credential carries `client_id`. The code exchange adds an ID token,
  with `aud` the `client_id`, no `cap` and no `at_hash` (D-66), and starts the sign-in's family
  of refresh tokens. A renewal adds one too, as OpenID Connect Core §12.2 allows and oidcc requires
  to renew: the same `iss`, `sub` and `aud`, the sign-in's `auth_time` and `sid`, and no `nonce`.

  **Renewal.** A refresh token is rotated on every use, strictly: one used twice revokes its
  family, and the revocation is kept even though the request fails. It lives the idle limit
  unused, and never past the sign-in's absolute limit from `auth_time`: for a workload's client,
  the installation's, an hour and twelve hours unless it sets others.

  **Who is refused, and how.** Whether a credential can be issued is decided before anything is
  consumed, under the lock role bindings change under, shared, so a refused request keeps
  the refresh token it presented, and the refusal is recorded after the transaction has rolled
  back, as a refused credential is (FM-16):

  - a `resource` outside the granted set, or one where the person holds no role, is
    `invalid_target`;
  - a person disabled, or with no role in the client's own application, renewing without a
    `resource`, is `invalid_grant`: the sign-in is over for that client.

  A code presented with another client, redirect URI or verifier than its own is refused and
  stays usable (attesto 2.23.0). A code that matches is claimed outside any transaction, so
  it stays claimed even when the exchange then fails. A code presented again by the client it was
  issued to, with its redirect URI and verifier, revokes the family its first exchange started;
  presented by another client, it is refused and revokes nothing.

  **The terminal**, `ehosctl`, is a public client: it sends its `client_id` and no
  assertion, and the PKCE verifier is what proves the code is its own. Its credentials are for
  EHOS's API, which a request naming no `resource`, or EHOS's issuer, gets, or for an application ×
  environment where a role is bound to the person, named by its address. One where none is bound
  answers `invalid_target` and is recorded as the console records it, `no_capability` in that
  application × environment (P-4); an address that is no application's is recorded as
  `invalid_target`; one bound that grants nothing is refused as any credential is (FM-16). Its sign-in lives seven days from the person's sign-in at EHOS, and a refresh token
  three days unused (`Ehos.SignIn.Client.limits/1`).

  **An assistant** (D-214), such as `mcp-inspector`, is public as the terminal is, unless its
  document names `private_key_jwt`: then it proves itself with an assertion at each request, as a
  workload does, and one without is `invalid_client` (D-219). Each request
  returns one assistant token (`Ehos.Credentials.issue_for_assistant/5`), for the `mcp` role's
  address its sign-in was consented for (D-215), which a request may name as its `resource`, in
  any of its forms, or leave out; any other `resource`, an application's address, EHOS's issuer or
  another environment's address, is `invalid_target`, recorded. Once no environment of that name
  exists, or the one that does has another id, the sign-in yields nothing, and `mcp-inspector`'s
  yields nothing for a production environment. No ID token. Its sign-in
  lives the installation's assistant limits, seven days and one day unused unless it sets less,
  and `mcp-inspector`'s at most a day; each refresh is decided again, for someone who may open the
  console, and may narrow the scope, keeping read whenever it keeps write.

  **A recipient of the `ei` role** (D-EI), `recipient:<id>`, takes only the client credentials
  grant, with an assertion whose header's `kid` names one of its live keys, verified against that
  key alone, so the key that signed is known. Each request returns one credential
  (`Ehos.Credentials.issue_for_recipient/4`) for the role's address, which a request may name as
  its `resource`, byte for byte, or leave out; any other `resource`, or none set for the role, is
  `invalid_target`, and any `scope` is `invalid_scope`. A refused assertion is
  `invalid_client`, as any client's, and recorded within D-145's bound: per recipient when its
  `client_id` names one EHOS has, in one bucket otherwise.
  """

  import Ecto.Query, only: [from: 2]

  alias Attesto.AuthorizationCode
  alias Attesto.ClientAssertion
  alias Attesto.IDToken
  alias Attesto.RefreshToken
  alias Attesto.Secret
  alias Ehos.Accounts
  alias Ehos.Accounts.{Factors, Person, Scope}
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Clock
  alias Ehos.Credentials
  alias Ehos.DeploymentIdentities.Exchange
  alias Ehos.Deployments
  alias Ehos.EiRecipients
  alias Ehos.Repo
  alias Ehos.Repo.Prune
  alias Ehos.SignIn
  alias Ehos.SignIn.{AssistantClients, Client, Clients, CodeStore, PersonExchange, RefreshStore}
  alias Ehos.Workloads

  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"
  # RFC 7523 §3 leaves the bound to the server; an assertion is made for one request.
  @assertion_max_lifetime_seconds 300
  # The algorithms a client's key may sign with: the operator generates Ed25519 keys (D-64).
  @assertion_algs ["Ed25519", "EdDSA"]
  # D-219: a listed assistant's client may also sign with RS256, as ChatGPT does. RS256 is outside
  # attesto's FAPI policy, which is then off: `Ehos.SignIn.AssistantClients` keeps only the keys
  # attesto verifies with these algorithms, Ed25519 and RSA of 2048 bits or more, when it fetches
  # them.
  @assistant_assertion_algs @assertion_algs ++ ["RS256"]
  # What a used assertion's jti may be, as `sign_in_client_assertions` keeps it.
  @max_jti_bytes 255
  # How long past its expiry a used assertion is kept: more than replicas' clocks disagree by.
  @assertion_kept_after_expiry_seconds 60
  # D-257 (#2952): why a sign-in without a second factor gets no credential while one is required.
  @second_factor_required "a second factor is required; add one in the console, then sign in again"

  @typedoc """
  A response of the token endpoint: its body, its HTTP status and OAuth error, or, past a limit of
  a caller EHOS knows, why and how long until the limit's window ends.
  """
  @type response ::
          {:ok, map()}
          | {:error, 400 | 401, error :: String.t(), description :: String.t()}
          | {:slow_down, description :: String.t(), retry_after_ms :: non_neg_integer()}

  @typedoc "A response of the revocation endpoint: whether it ended a sign-in, or its error."
  @type revocation ::
          {:ok, :ended | :nothing}
          | {:error, 400 | 401, error :: String.t(), description :: String.t()}

  @doc "The token endpoint's path, under the issuer."
  @spec path() :: String.t()
  def path, do: "/oauth/token"

  @doc """
  The client authentication methods EHOS accepts, and the algorithms it accepts assertions in:
  `private_key_jwt` for a workload's pages (D-64) and for a listed assistant's client whose
  document names it (D-219), and `none` for the terminal (D-89), the other assistants' clients
  (D-214) and the token exchange, whose proof is GitHub's token (D-110). The algorithms are each
  client's together: Ed25519 for a workload, `RS256` as well for an assistant's client.
  """
  @spec authentication() :: {[String.t()], [String.t()]}
  def authentication, do: {["private_key_jwt", "none"], @assistant_assertion_algs}

  @doc "Serves a token request, its form's parameters as `params`."
  @spec token(map()) :: response()
  def token(params) when is_map(params) do
    cond do
      # D-112: a person's credential, presented by their application's workload, which proves
      # itself as at its sign-in; counted against the person it names, or the client (#777).
      params["grant_type"] == Exchange.grant_type() and
          params["subject_token_type"] == PersonExchange.subject_token_type() ->
        with :ok <- served(),
             {:ok, client} <- authenticate(params) do
          PersonExchange.exchange(client, params, &exchange_within_rate(client, &1))
        end

      # D-110: GitHub's token is the proof; no client authenticates.
      params["grant_type"] == Exchange.grant_type() ->
        with :ok <- served(), do: Exchange.exchange(params)

      true ->
        with :ok <- served(),
             {:ok, client} <- authenticate(params) do
          grant(client, params["grant_type"], params)
        end
    end
  end

  # D-81: at most this many client credentials requests a minute from one client, counted once it
  # has proved its key, so nobody else can spend a client's allowance by naming it. The sign-in
  # grants, which every person signed in renews, are not counted.
  @token_limit 60
  @token_window_ms 60_000
  # #777: a person's exchanges, all of them through one client together, at most this many times
  # one person's, so the people a workload holds credentials for do not multiply its work without
  # end.
  @exchange_ceiling_factor 10

  defp within_rate(%Client{client_id: client_id}), do: within_rate("token:#{client_id}", 1)

  # D-112 (#777): an exchange naming a person `PersonExchange` trusts is counted against that
  # person through this client, apart from every other person's and from the client's own
  # requests, then against the ceiling of all its persons' together; one past its own allowance
  # does not spend the ceiling. Any other is the client's own request.
  defp exchange_within_rate(%Client{client_id: client_id}, {:person, person}) do
    with :ok <- within_rate("token:exchange:#{client_id}:#{person}", 1),
         do: within_rate("token:exchange:#{client_id}", @exchange_ceiling_factor)
  end

  defp exchange_within_rate(client, :client), do: within_rate(client)

  defp within_rate(bucket, factor) do
    case Ehos.RateLimit.current().hit(bucket, @token_window_ms, @token_limit * factor, 1) do
      {:allow, _count} -> :ok
      {:deny, retry_after_ms} -> {:slow_down, "too many token requests", retry_after_ms}
    end
  end

  # D-89: at most this many renewals a minute of one terminal sign-in, counted by the refresh
  # token's family, so a person who holds the token cannot flood the record with credentials or
  # refusals. A command needs one or two; a script several.
  @terminal_renewal_limit 60

  # D-214: an assistant's sign-in, as the terminal's.
  defp public_within_rate(%Client{kind: kind} = client, %{"refresh_token" => presented})
       when kind in [:terminal, :assistant] and is_binary(presented) do
    case RefreshStore.get(Secret.hash(presented)) do
      {:ok, %{family_id: family}} ->
        family_within_rate(client, family)

      :error ->
        :ok
    end
  end

  defp public_within_rate(_client, _params), do: :ok

  defp family_within_rate(client, family) do
    case Ehos.RateLimit.current().hit(
           "token:#{client.client_id}:#{family}",
           @token_window_ms,
           @terminal_renewal_limit,
           1
         ) do
      {:allow, _count} -> :ok
      {:deny, retry_after_ms} -> {:slow_down, "too many token requests", retry_after_ms}
    end
  end

  @grant_types ["authorization_code", "refresh_token", "client_credentials"]

  # D-81: a client uses only the grants its deployment allows: the code and its renewal when it
  # signs people in, the client credentials grant when it reads the people or sends mail (D-140).
  defp grant(client, grant_type, params) when grant_type in @grant_types do
    cond do
      not allowed_grant?(client, grant_type) ->
        {:error, 400, "unauthorized_client", "this client may not use #{grant_type}"}

      grant_type == "authorization_code" ->
        exchange(client, params)

      grant_type == "refresh_token" ->
        with :ok <- public_within_rate(client, params), do: refresh(client, params)

      true ->
        with :ok <- within_rate(client), do: client_credentials(client, params)
    end
  end

  defp grant(_client, _grant_type, _params),
    do:
      {:error, 400, "unsupported_grant_type",
       "authorization_code, refresh_token or client_credentials"}

  defp allowed_grant?(client, "client_credentials"), do: Client.calls_as_itself?(client)
  defp allowed_grant?(client, grant_type), do: grant_type in client.grant_types

  # attesto signs ID tokens only under an https issuer (RFC 8414 §2), as a release has. Refused
  # before anything is consumed, so a code is not claimed where nothing could be issued for it.
  defp served do
    if URI.parse(Credentials.issuer()).scheme == "https",
      do: :ok,
      else: {:error, 400, "invalid_request", "sign-in needs EHOS's issuer to be https"}
  end

  ## The client

  defp authenticate(
         %{"client_assertion_type" => @assertion_type, "client_assertion" => assertion} = params
       )
       when is_binary(assertion) do
    with {:ok, client_id} <- ClientAssertion.peek_client_id(assertion),
         true <- params["client_id"] in [nil, client_id],
         {:ok, %Client{auth_method: :private_key_jwt} = client} <- Clients.fetch(client_id),
         {:ok, client} <- signing_key(client, assertion),
         {:ok, claims} <-
           ClientAssertion.verify(
             assertion,
             client_id,
             audiences(),
             client.jwks,
             [max_lifetime: @assertion_max_lifetime_seconds, now: Clock.unix_now()] ++
               assertion_policy(client)
           ),
         :ok <- use_once(client_id, claims) do
      {:ok, client}
    else
      _refused -> client_refused(assertion)
    end
  end

  # D-89, D-214: a public client, the terminal, `mcp-inspector` while it is on, or a listed
  # assistant's client while its document is not refused, names itself and sends nothing to prove
  # it; no other client may, and none other is looked up.
  defp authenticate(%{"client_id" => client_id} = params) when is_binary(client_id) do
    with false <- credentials_sent?(params),
         true <- client_id in Client.loopback_ids() or AssistantClients.url?(client_id),
         # D-219: a listed client whose document names `private_key_jwt` always proves itself.
         {:ok, %Client{auth_method: :none} = client} <- Clients.fetch(client_id) do
      {:ok, client}
    else
      # D-214: a listed client whose document is refused now, or a URL no longer listed.
      :error -> {:error, 401, "invalid_client", not_accepted(client_id)}
      _refused -> {:error, 401, "invalid_client", "private_key_jwt is required"}
    end
  end

  defp authenticate(_params),
    do: {:error, 401, "invalid_client", "private_key_jwt is required"}

  # D-EI: a recipient's assertion names its key in the header's `kid`, and is verified against that
  # one live key, so the key that signed is known rather than found by trying each. None, or one
  # that is not a live key of this recipient, is refused.
  defp signing_key(%Client{kind: :recipient, jwks: %{"keys" => keys}} = client, assertion) do
    with {:ok, %{"kid" => kid}} when is_binary(kid) <- Joken.peek_header(assertion),
         [key] <- Enum.filter(keys, &(&1["kid"] == kid)) do
      {:ok, %{client | jwks: %{"keys" => [key]}, key_id: kid}}
    else
      _none -> {:error, :no_such_key}
    end
  end

  defp signing_key(client, _assertion), do: {:ok, client}

  # D-EI: a recipient's refused assertion is recorded, bounded per recipient it names; any other
  # client's is answered alone, as before.
  defp client_refused(assertion) do
    _ =
      with {:ok, "recipient:" <> _ = client_id} <- ClientAssertion.peek_client_id(assertion) do
        EiRecipients.token_refused(client_id, :invalid_client)
      end

    {:error, 401, "invalid_client", "client authentication failed"}
  end

  defp not_accepted(client_id) do
    if AssistantClients.url?(client_id),
      do: "EHOS does not accept this client now",
      else: "private_key_jwt is required"
  end

  # D-64: a workload's key is Ed25519, under attesto's FAPI policy. D-219: an assistant's client's
  # keys are the Ed25519 and RSA keys of 2048 bits or more of its document's `jwks_uri`, kept when
  # fetched, and the key's type decides the algorithm: RS256 for RSA, Ed25519 for Ed25519.
  defp assertion_policy(%Client{kind: :assistant}),
    do: [accepted_algs: @assistant_assertion_algs, enforce_fapi_alg_policy: false]

  defp assertion_policy(%Client{}), do: [accepted_algs: @assertion_algs]

  # RFC 7523 §3: the authorization server's issuer, or its token endpoint.
  defp audiences, do: [Credentials.issuer(), Credentials.issuer() <> path()]

  # D-64: an assertion is accepted once, on every replica. Its row lives at least a minute past the
  # assertion's expiry, longer than replicas' clocks disagree, until `prune_client_assertions/0`
  # removes it. A replay after that is refused by `ClientAssertion.verify/5`, which compares the
  # assertion's expiry with the clock, not by the row (#162).
  defp use_once(client_id, %{"jti" => jti, "exp" => exp}) do
    # One the table cannot keep is refused, not a 500: longer than its column, or holding U+0000,
    # which JSON allows and PostgreSQL does not.
    if byte_size(jti) > @max_jti_bytes or String.contains?(jti, <<0>>),
      do: {:error, :invalid_jti},
      else: keep_once(client_id, jti, exp)
  end

  defp keep_once(client_id, jti, exp) do
    case Repo.insert_all(
           SignIn.ClientAssertion,
           [%{client_id: client_id, jti: jti, expires_at: exp}],
           on_conflict: :nothing
         ) do
      {1, _rows} -> :ok
      {0, _rows} -> {:error, :replayed}
    end
  end

  @doc """
  Removes the used client assertions that expired more than a minute ago (#162).
  `Ehos.SignIn.Pruner` calls it on a schedule; no token request prunes.
  """
  @spec prune_client_assertions() :: :ok
  def prune_client_assertions do
    kept = Clock.unix_now() - @assertion_kept_after_expiry_seconds

    _deleted =
      Prune.delete_before(SignIn.ClientAssertion, :expires_at, kept)

    :ok
  end

  ## Revocation

  @doc """
  Serves a revocation request (RFC 7009), its form's parameters as `params`: the terminal ends its
  own sign-in (D-89), and an assistant its own (D-214), with an assertion or without one when its
  client proves itself with a key (D-219). Only these clients may ask, and only their own refresh
  tokens are revoked:
  the whole family of the one presented, recorded as `sign_in.revoke`. Anything else presented, an
  unknown token, one already revoked or a credential, changes nothing, and is `{:ok, :nothing}`: the
  endpoint answers it as served (RFC 7009 §2.2), and counts it against its caller's address (D-262).
  """
  @spec revoke(map()) :: revocation()
  def revoke(params) when is_map(params) do
    with {:ok, %Client{kind: kind} = client} when kind in [:terminal, :assistant] <-
           revoking(params),
         token when is_binary(token) <- params["token"] do
      {:ok, revoke_terminal(client, token)}
    else
      {:ok, %Client{}} ->
        {:error, 400, "unauthorized_client",
         "only the terminal or an assistant revokes its own tokens"}

      {:error, _status, _error, _description} = refused ->
        refused

      _no_token ->
        {:error, 400, "invalid_request", "token is required"}
    end
  end

  # D-219: revocation asks no client authentication (`revocation_endpoint_auth_methods_supported`
  # is `none`), so a listed assistant's client that proves itself with a key at the token endpoint
  # may name itself here with no assertion, as a public one does. The refresh token it presents is
  # the proof, and only that token's own family is revoked. One that sends an assertion has it
  # checked.
  defp revoking(params) do
    case authenticate(params) do
      {:error, 401, _error, _description} = refused -> keyed_assistant(params, refused)
      authenticated -> authenticated
    end
  end

  defp keyed_assistant(%{"client_id" => client_id} = params, refused) when is_binary(client_id) do
    with false <- credentials_sent?(params),
         true <- AssistantClients.url?(client_id),
         {:ok, %Client{kind: :assistant, auth_method: :private_key_jwt} = client} <-
           Clients.fetch(client_id) do
      {:ok, client}
    else
      _not_one -> refused
    end
  end

  defp keyed_assistant(_params, refused), do: refused

  # A request that sends anything to prove its client is authenticated by that proof alone.
  defp credentials_sent?(params),
    do:
      Enum.any?(
        ~w(client_assertion client_assertion_type client_secret),
        &Map.has_key?(params, &1)
      )

  # The family is revoked whenever the token is the terminal's; the record names the person while
  # they exist.
  defp revoke_terminal(client, token) do
    with {:ok, record} <- RefreshStore.get(Secret.hash(token)),
         true <- record.data.client_id == client.client_id do
      {:ok, :ok} =
        Repo.transact(fn ->
          :ok = RefreshStore.revoke_family(record.family_id)
          :ok = record_revocation(Repo.get(Person, record.data.subject), client)
          {:ok, :ok}
        end)

      :ended
    else
      _nothing_to_revoke -> :nothing
    end
  end

  defp record_revocation(%Person{} = person, client) do
    _ =
      Audit.allowed!(Scope.api(person), "sign_in.revoke",
        subject_id: person.id,
        details: %{"client_id" => client.client_id, "how" => "logout"}
      )

    :ok
  end

  defp record_revocation(nil, _client), do: :ok

  ## The client credentials grant

  # D-EI: a recipient's credential is for the `ei` role's address alone, which `resource` may name
  # byte for byte or leave out; without the address set, the role is off and nothing is issued.
  # Refused requests are recorded within D-145's bound, as a refused assertion is.
  defp client_credentials(%Client{kind: :recipient} = client, params) do
    address = EiRecipients.Settings.current().address()

    cond do
      Map.has_key?(params, "scope") ->
        recipient_refused(client, :invalid_scope)
        {:error, 400, "invalid_scope", "client_credentials takes no scope"}

      is_nil(address) or params["resource"] not in [nil, address] ->
        recipient_refused(client, :invalid_target)
        {:error, 400, "invalid_target", "the only resource is the ei role's address"}

      true ->
        {:ok, issued} =
          Credentials.issue_for_recipient(
            client.recipient,
            client.client_id,
            client.key_id,
            address
          )

        {:ok,
         %{
           "access_token" => issued.token,
           "token_type" => "Bearer",
           "expires_in" => Credentials.lifetime_seconds()
         }}
    end
  end

  # D-81: the workload's own credential for EHOS's API. RFC 8707's `resource` may name EHOS's
  # issuer, or nothing; a `scope` is refused, as the credential carries none. No refresh token
  # and no ID token (RFC 6749 §4.4.3): the workload asks again, with a new assertion.
  defp client_credentials(client, params) do
    cond do
      Map.has_key?(params, "scope") ->
        {:error, 400, "invalid_scope", "client_credentials takes no scope"}

      params["resource"] not in [nil, Credentials.issuer()] ->
        {:error, 400, "invalid_target", "the only resource is EHOS's issuer"}

      true ->
        {application_id, environment_id} = client.workload

        # Made by its deployment's decision; one deployed before D-81's step 6 is made here, once.
        {:ok, workload} =
          Repo.transact(fn -> {:ok, Workloads.ensure!(application_id, environment_id)} end)

        {:ok, issued} = Credentials.issue_for_workload(workload, client.client_id)

        {:ok,
         %{
           "access_token" => issued.token,
           "token_type" => "Bearer",
           "expires_in" => Credentials.lifetime_seconds()
         }}
    end
  end

  defp recipient_refused(%Client{client_id: client_id}, reason),
    do: EiRecipients.token_refused(client_id, reason)

  ## The code exchange

  defp exchange(client, %{"code" => code} = params) when is_binary(code) do
    # Outside any transaction: a code claimed stays claimed whatever follows (Ehos.SignIn.CodeStore).
    redeemed =
      AuthorizationCode.redeem(CodeStore, code, redemption(client, params), now: Clock.unix_now())

    with {:ok, grant} <- redeemed,
         {:ok, person} <- person(grant.subject),
         :ok <- within_limit(client, grant.claims["auth_time"]),
         {:ok, audiences} <-
           code_audiences(person, client, grant.claims, params["resource"]) do
      issue_at_exchange(client, code, grant, person, audiences, params["resource"])
    else
      # RFC 9700 §4.14: the sign-in the code started is revoked, if it is this client's: another
      # client holding the code may not end it. attesto compares the client before it reports a
      # reuse, so this holds the rule again here, where EHOS revokes, whatever attesto checks.
      {:error, {:reuse, %{family_id: family}}} when is_binary(family) ->
        if RefreshStore.client_of(family) in [nil, client.client_id],
          do: :ok = RefreshStore.revoke_family(family)

        invalid_grant("the code was used before")

      {:error, {:reuse, _meta}} ->
        invalid_grant("the code was used before")

      {:error, :invalid_target} ->
        {:error, 400, "invalid_target", "not in the sign-in's granted set"}

      {:error, :production} ->
        refused_production()

      {:error, reason} ->
        invalid_grant(reason)
    end
  end

  defp exchange(_client, _params), do: {:error, 400, "invalid_request", "code is required"}

  # A verifier only when one was sent: attesto refuses a code bound to a challenge without one,
  # and redeems one issued without a challenge only without one, which a conformance build's
  # clients alone are issued (D-66). Every code a release issues is bound, so nothing changes there.
  defp redemption(client, params) do
    redemption = %{redirect_uri: params["redirect_uri"] || "", client_id: client.client_id}

    case params["code_verifier"] do
      nil -> redemption
      verifier -> Map.put(redemption, :code_verifier, verifier)
    end
  end

  # D-64: the one resource named, if it is in the granted set; naming none, the client's own
  # application, then the others the request named, in its order, for the first where the person
  # holds a role: never an application only D-88 put in the granted set, even when a role was
  # removed since the code was issued. Either way only those the client may still get credentials
  # for: an agreement withdrawn since the code was issued takes its application out (D-70).
  # D-89: the terminal's, decided as at a renewal.
  defp code_audiences(person, %Client{kind: :terminal} = client, _claims, resource) do
    with {:ok, audience} <- terminal_audience(person, client, resource), do: {:ok, [audience]}
  end

  defp code_audiences(person, %Client{kind: :assistant} = client, claims, resource) do
    with {:ok, audience} <- assistant_audience(person, client, claims, resource),
         do: {:ok, [audience]}
  end

  defp code_audiences(person, client, claims, nil) do
    requested = Map.get(claims, "requested", claims["granted"])

    case Enum.filter(List.wrap(requested), &(&1 in Map.values(client.resources))) do
      [] -> refuse_target(person, client, nil)
      audiences -> {:ok, audiences}
    end
  end

  defp code_audiences(person, client, claims, resource) do
    case named(person, client, claims["granted"], resource) do
      {:ok, audience} -> {:ok, [audience]}
      error -> error
    end
  end

  defp issue_at_exchange(client, code, grant, person, audiences, resource) do
    client
    |> exchange_decided(code, grant, person, audiences)
    |> exchanged(client, person, resource)
  end

  defp exchange_decided(client, code, grant, person, audiences) do
    Repo.transact(fn ->
      :ok = Authority.lock_bindings(:shared)
      :ok = lock_terminals(client, person.id)
      # Read again under the lock: a person disabled meanwhile is refused.
      person = Repo.get!(Person, person.id)

      case exchange_stopped(client, grant, person) ||
             Enum.find(audiences, &capable?(client, person, &1)) do
        :ended -> {:error, :session_ended}
        :second_factor_required -> {:error, :second_factor_required}
        :terminal_signed_out -> {:error, :terminal_signed_out}
        :without_console -> {:error, :without_console}
        %DateTime{} -> {:error, {:disabled, List.first(audiences)}}
        nil -> {:error, {:no_role, List.first(audiences)}}
        audience -> {:ok, issue_tokens(client, code, grant, person, audience)}
      end
    end)
  end

  # What stops an exchange whatever its audiences, in the order it is answered.
  defp exchange_stopped(client, grant, person) do
    session_ended(grant.claims["sid"]) || person.disabled_at ||
      terminal_signed_out(client, grant, person) ||
      (without_console?(client, person) && :without_console) ||
      (second_factor_required?(grant.claims, person) && :second_factor_required)
  end

  # D-257 (#2952): while a second factor is required of the person, a sign-in that gave none gets
  # no credential: neither at the exchange of its code, made before the day, nor at a renewal.
  defp second_factor_required?(claims, person) do
    claims |> Map.get("factors") |> Factors.from_claims() |> Factors.count() == 1 and
      Accounts.second_factor_required_now?(person)
  end

  defp issue_tokens(client, code, grant, person, audience) do
    auth_time = grant.claims["auth_time"]
    scopes = SignIn.client_scopes(client, grant.scope)

    # D-214: issued before the credential, whose assistant token names the sign-in it started.
    {:ok, refresh} =
      AuthorizationCode.issue_refresh_and_finalize(
        CodeStore,
        code,
        grant,
        RefreshStore,
        %{
          subject: grant.subject,
          client_id: client.client_id,
          scope: scopes,
          resource: grant.resource,
          auth_time: auth_time,
          # D-215: an assistant's environment, by id, beside the address it was consented for.
          # D-257: how the person signed in, which every renewal copies.
          claims:
            grant.claims
            |> Map.take(["granted", "sid", "environment", "factors"])
            |> keyed(client)
        },
        ttl: refresh_ttl(client, auth_time),
        now: Clock.unix_now()
      )

    {:ok, issued} = issue_credential(client, person, audience, scopes, refresh.family_id)
    {:ok, id_token} = id_token(client, person, grant.claims, scopes)
    response(issued, refresh.token, id_token, scopes)
  end

  defp exchanged({:ok, body}, _client, _person, _resource), do: {:ok, body}

  defp exchanged({:error, :session_ended}, _client, _person, _resource),
    do: invalid_grant("the session signed out")

  defp exchanged({:error, :second_factor_required}, _client, _person, _resource),
    do: invalid_grant(@second_factor_required)

  defp exchanged({:error, :terminal_signed_out}, %Client{kind: :assistant}, _person, _resource),
    do: invalid_grant("the person's sign-ins from their computer were ended; sign in again")

  defp exchanged({:error, :terminal_signed_out}, _client, _person, _resource),
    do: invalid_grant("the person's terminals were signed out after this sign-in; sign in again")

  defp exchanged({:error, :without_console}, client, person, resource),
    do: refuse_without_console(person, client, resource)

  defp exchanged({:error, {:disabled, audience}}, client, person, _resource) do
    :ok =
      Credentials.record_refusal_for_client(
        person,
        recorded_audience(audience),
        client.client_id,
        :forbidden
      )

    invalid_grant("the person may not sign in")
  end

  defp exchanged({:error, {:no_role, audience}}, client, person, resource) do
    :ok = Credentials.record_refusal_for_client(person, audience, client.client_id)
    refused(resource, "no role in any application of the sign-in")
  end

  ## Renewal

  defp refresh(client, %{"refresh_token" => presented} = params) when is_binary(presented) do
    with {:ok, record} <- found(RefreshStore.get(Secret.hash(presented))),
         true <- record.data.client_id == client.client_id || {:error, :client_mismatch},
         true <- with_key_if_keyed?(record, client) || {:error, "the sign-in was made with a key"} do
      cond do
        record.consumed ->
          rotate_reused(client, presented)

        scopes = narrowed(client, record.data.scope, params["scope"]) ->
          # D-80: this renewal issues the scopes asked for; the refresh token keeps the grant's.
          renew(
            client,
            presented,
            %{record | data: %{record.data | scope: scopes}},
            params["resource"]
          )

        true ->
          {:error, 400, "invalid_scope", refused_scope(client)}
      end
    else
      {:error, reason} -> invalid_grant(reason)
    end
  end

  defp refresh(_client, _params),
    do: {:error, 400, "invalid_request", "refresh_token is required"}

  # D-219: a sign-in made by a client that proved itself with a key keeps that mark, so it is renewed
  # only with a key, also once the client's document names `none`.
  defp keyed(claims, %Client{auth_method: :private_key_jwt}),
    do: Map.put(claims, "auth_method", "private_key_jwt")

  defp keyed(claims, _client), do: claims

  defp with_key_if_keyed?(record, client),
    do:
      record.data.claims["auth_method"] != "private_key_jwt" or
        client.auth_method == :private_key_jwt

  # RFC 6749 §6: a renewal may ask for fewer of the sign-in's scopes, never another; none asked is
  # all of them. Checked before the refresh token is rotated, so a refused one stays usable.
  # D-214: an assistant's renewal names only scopes of the sign-in, at least one, and keeps read
  # whenever it keeps write.
  defp narrowed(client, granted, nil), do: SignIn.client_scopes(client, granted)

  defp narrowed(%Client{kind: :assistant} = client, granted, requested)
       when is_binary(requested) do
    asked = String.split(requested, " ", trim: true)
    granted = SignIn.client_scopes(client, granted)

    with [_ | _] <- asked,
         true <- Enum.all?(asked, &(&1 in granted)),
         {:ok, scopes} <- SignIn.assistant_scopes(asked) do
      scopes
    else
      _refused -> nil
    end
  end

  defp narrowed(_client, granted, requested) when is_binary(requested) do
    asked = String.split(requested, " ", trim: true)
    granted = SignIn.granted_scopes(granted)

    if "openid" in asked and Enum.all?(asked, &(&1 in granted)),
      do: Enum.filter(granted, &(&1 in asked))
  end

  defp narrowed(_client, _granted, _requested), do: nil

  defp refused_scope(%Client{kind: :assistant}),
    do: "a renewal asks for none beyond the sign-in's scopes, and for write only with read"

  defp refused_scope(_client), do: "a renewal asks for openid and none beyond the sign-in's"

  # A token already rotated, presented again: attesto revokes its family, which is kept.
  defp rotate_reused(client, presented) do
    {:error, reason} = rotate(client, presented, Client.limits(client).idle)
    invalid_grant(reason)
  end

  defp renew(client, presented, record, resource) do
    with :ok <- unexpired(record),
         {:ok, person} <- person(record.data.subject),
         :ok <- within_limit(client, record.data.auth_time),
         {:ok, audience} <- refresh_audience(person, client, record.data.claims, resource) do
      client
      |> renew_decided(presented, record, person, audience)
      |> renewal(client, person, audience, resource)
    else
      {:error, :invalid_target} ->
        {:error, 400, "invalid_target", "not in the sign-in's granted set"}

      {:error, :resource_required} ->
        {:error, 400, "invalid_request", "resource is required: the client is no application's"}

      {:error, :production} ->
        refused_production()

      {:error, reason} ->
        invalid_grant(reason)
    end
  end

  defp renew_decided(client, presented, record, person, audience) do
    Repo.transact(fn ->
      :ok = Authority.lock_bindings(:shared)
      # Read again under the lock: a person disabled meanwhile is refused.
      person = Repo.get!(Person, person.id)

      cond do
        SignIn.session_ended?(record.data.claims["sid"]) ->
          {:ok, {:error, "the session signed out"}}

        second_factor_required?(record.data.claims, person) ->
          {:ok, {:error, @second_factor_required}}

        person.disabled_at ->
          {:error, :disabled}

        without_console?(client, person) ->
          {:error, :without_console}

        # Committed whatever rotation answers: a revocation it made is kept.
        capable?(client, person, audience) ->
          {:ok, rotated(client, presented, record, person, audience)}

        true ->
          {:error, :no_role}
      end
    end)
  end

  defp renewal({:ok, {:ok, body}}, _client, _person, _audience, _resource), do: {:ok, body}

  defp renewal({:ok, {:error, reason}}, _client, _person, _audience, _resource),
    do: invalid_grant(reason)

  defp renewal({:error, :without_console}, client, person, _audience, resource),
    do: refuse_without_console(person, client, resource)

  defp renewal({:error, :disabled}, client, person, audience, _resource) do
    :ok =
      Credentials.record_refusal_for_client(
        person,
        recorded_audience(audience),
        client.client_id,
        :forbidden
      )

    invalid_grant("the person may not sign in")
  end

  defp renewal({:error, :no_role}, client, person, audience, resource) do
    :ok = Credentials.record_refusal_for_client(person, audience, client.client_id)
    refused(resource, "no role in the client's application")
  end

  defp rotated(client, presented, record, person, audience) do
    case rotate(client, presented, refresh_ttl(client, record.data.auth_time)) do
      {:ok, rotated} ->
        scopes = SignIn.client_scopes(client, record.data.scope)
        {:ok, issued} = issue_credential(client, person, audience, scopes, rotated.family_id)
        {:ok, id_token} = id_token(client, person, renewal_claims(record), scopes)
        {:ok, response(issued, rotated.token, id_token, scopes)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # A renewal's ID token names the sign-in it continues, and no nonce (OpenID Connect Core §12.2):
  # oidcc refuses a refresh response without one, after the refresh token was already rotated.
  defp renewal_claims(record),
    do: %{"auth_time" => record.data.auth_time, "sid" => record.data.claims["sid"]}

  # D-64: attesto is not given `resource`, which would narrow the successor for good; EHOS checks
  # the one requested against the granted set itself.
  defp rotate(client, presented, ttl) do
    RefreshToken.rotate(RefreshStore, presented,
      client_id: client.client_id,
      ttl: ttl,
      rotation_grace_seconds: 0,
      now: Clock.unix_now()
    )
  end

  defp refresh_audience(person, %Client{kind: :terminal} = client, _claims, resource),
    do: terminal_audience(person, client, resource)

  defp refresh_audience(person, %Client{kind: :assistant} = client, claims, resource),
    do: assistant_audience(person, client, claims, resource)

  defp refresh_audience(_person, %Client{own: own}, _claims, nil) when is_binary(own),
    do: {:ok, own}

  # A client that is no application's names, on every renewal, the application it renews for.
  defp refresh_audience(_person, _client, _claims, nil), do: {:error, :resource_required}

  defp refresh_audience(person, client, claims, resource),
    do: named(person, client, claims["granted"], resource)

  # A refusal decided under the lock: for a resource named, of that one (invalid_target); naming
  # none, or for a person disabled, of the sign-in for this client (invalid_grant).
  defp refused(resource, _description) when is_binary(resource),
    do: {:error, 400, "invalid_target", "no role there"}

  defp refused(_resource, description), do: invalid_grant(description)

  defp unexpired(%{expires_at: expires_at}) do
    if expires_at > Clock.unix_now(), do: :ok, else: {:error, :expired}
  end

  ## Shared

  # The audience a `resource` names for `client`, if it is in the sign-in's granted set. Any other
  # is refused and recorded (D-64), as a credential refused is.
  defp named(person, client, granted, resource) do
    with true <- is_binary(resource),
         {:ok, audience} <- Map.fetch(client.resources, resource),
         true <- audience in List.wrap(granted) do
      {:ok, audience}
    else
      _outside -> refuse_target(person, client, resource)
    end
  end

  # D-89: EHOS's API, named by its issuer or by nothing, or an application × environment where a
  # role is bound to the person, named by its address; any other is refused and recorded.
  defp terminal_audience(person, client, resource) do
    issuer = Credentials.issuer()

    cond do
      # A person disabled is refused as such under the lock, whatever they named, and recorded so.
      resource in [nil, issuer] or person.disabled_at ->
        {:ok, Credentials.ehos_audience()}

      audience = is_binary(resource) && bound_at(person, resource) ->
        {:ok, audience}

      audience = is_binary(resource) && addressed(resource) ->
        refuse_unbound(person, client, audience)

      true ->
        refuse_target(person, client, resource)
    end
  end

  # D-214, D-215: an assistant's one audience, the address its sign-in was consented for, with its
  # environment. A request names it, in any of its forms, or nothing; another, an application's
  # address, EHOS's issuer or another environment's, is refused and recorded, so an assistant
  # reaches an application only through the role's exchange, and only in that environment. A
  # sign-in made before D-215 was consented for the root and names no environment's id.
  defp assistant_audience(person, client, claims, resource) do
    consented = claims |> Map.get("granted") |> List.wrap() |> List.first()

    with {:ok, environment} <- consented_environment(consented, claims["environment"]),
         :ok <- consented_address(person, client, consented, resource),
         :ok <- reached_by(person, client, environment) do
      {:ok, {consented, environment}}
    end
  end

  # D-215: the environment the consented address names now, while it is the one consented for: an
  # environment created again under a removed one's name gets none of its sign-ins.
  defp consented_environment(consented, environment_id) do
    case Credentials.assistant_environment(consented) do
      {:ok, ^consented, environment} when environment_id in [nil, environment.id] ->
        {:ok, environment}

      _gone ->
        {:error, :environment_gone}
    end
  end

  defp consented_address(_person, _client, _consented, nil), do: :ok

  defp consented_address(person, client, consented, resource) do
    case Credentials.assistant_environment(resource) do
      {:ok, ^consented, _environment} -> :ok
      _another -> refuse_target(person, client, resource)
    end
  end

  # D-215: `mcp-inspector` reaches no production environment, at the token endpoint either.
  defp reached_by(person, client, environment) do
    if Client.refused_in?(client, environment) do
      _ =
        Audit.refused(Scope.api(person), "credential.issue", :production,
          subject_id: person.id,
          details: %{"client_id" => client.client_id}
        )

      {:error, :production}
    else
      :ok
    end
  end

  defp refused_production,
    do: {:error, 400, "invalid_target", "this client reaches no production environment"}

  # An assistant's audience is its address and environment; a refusal records the address.
  defp recorded_audience({address, _environment}), do: address
  defp recorded_audience(audience), do: audience

  # D-214: an assistant token carries no authority, so whoever may sign an assistant in may have
  # one: `without_console?/2` decides it, before this, under the same lock.
  defp capable?(%Client{kind: :assistant}, _person, _audience), do: true
  defp capable?(_client, person, audience), do: Credentials.capable?(person, audience)

  # D-214: an assistant token names its sign-in, the refresh family, which the role's exchange
  # checks is still live.
  defp issue_credential(%Client{kind: :assistant} = client, person, audience, scopes, sign_in),
    do: Credentials.issue_for_assistant(person, client.client_id, scopes, sign_in, audience)

  defp issue_credential(client, person, audience, scopes, _sign_in),
    do: Credentials.issue_for_client(person, audience, client.client_id, scopes)

  # D-131: the terminal reaches EHOS's API and applications as the console's Credentials page does,
  # so it is exchanged and renewed only for someone who may open the console, decided under the
  # bindings' lock: whoever's `ehos.member` was removed since is refused, whatever they name.
  # D-214: an assistant, the same.
  defp without_console?(%Client{kind: kind}, person) when kind in [:terminal, :assistant],
    do: not Authority.console?(person)

  defp without_console?(_client, _person), do: false

  # Recorded as the console records it, and answered as a refusal of what was named.
  defp refuse_without_console(person, client, resource) do
    _ =
      Audit.refused(Scope.api(person), "credential.issue", :missing_capability,
        capability: "ehos.console.use",
        subject_id: person.id,
        details: %{"client_id" => client.client_id}
      )

    refused(resource, "this account may not use EHOS's console or terminal")
  end

  # P-4 (#376): an application × environment the person holds no role in is refused as the console
  # refuses the same credential (`Credentials.issue/2`): `no_capability`, in its scope, with the
  # roles considered. The answer on the wire stays `invalid_target` (RFC 8707).
  defp refuse_unbound(person, client, audience) do
    :ok = Credentials.record_refusal_for_client(person, audience, client.client_id)
    {:error, :invalid_target}
  end

  # The application × environment, `<application>/<environment>` by name, whose pages are at
  # `address` (D-68), among the environments not removed, or nil. The address's host is
  # `<application>.<environment>.<domain>` (`Deployments.web_address/2`); its first two labels are
  # looked up by name, and the address rebuilt from them must be the one given.
  defp addressed(address) do
    with %URI{host: host} when is_binary(host) <- URI.parse(address),
         [application, environment, _domain] <- String.split(host, ".", parts: 3),
         true <- Deployments.web_address(application, environment) == address,
         true <-
           Repo.exists?(from a in Ehos.Applications.Application, where: a.name == ^application),
         true <-
           Repo.exists?(from e in Ehos.Environments.current(), where: e.name == ^environment) do
      "#{application}/#{environment}"
    else
      _no_application -> nil
    end
  end

  defp bound_at(person, address) do
    Enum.find(Credentials.bound_audiences(person), fn audience ->
      [application, environment] = String.split(audience, "/", parts: 2)
      Deployments.web_address(application, environment) == address
    end)
  end

  defp refuse_target(person, client, resource) do
    _ =
      Audit.refused(Scope.api(person), "credential.issue", :invalid_target,
        subject_id: person.id,
        details: %{
          "client_id" => client.client_id,
          "resource" => resource && Audit.given(resource)
        }
      )

    {:error, :invalid_target}
  end

  # A session that signed out, under the lock its sign-out takes, before anything is issued for it.
  defp session_ended(sid), do: if(SignIn.session_ended?(sid), do: :ended)

  # D-89: under the lock signing a person's terminals out holds exclusively, taken before the person
  # is read, so a mark set meanwhile is seen.
  # D-214: an assistant's, signed out with the terminal's.
  defp lock_terminals(%Client{kind: kind}, person_id) when kind in [:terminal, :assistant],
    do: SignIn.lock_terminals(person_id, :shared)

  defp lock_terminals(_client, _person_id), do: :ok

  # D-89: a terminal's code issued no later than the person's terminals were last signed out (a
  # password changed, disabled, or a people manager's signing-out) is not exchanged.
  defp terminal_signed_out(%Client{kind: kind}, grant, %Person{terminals_signed_out_at: at})
       when kind in [:terminal, :assistant] and not is_nil(at) do
    issued = grant.claims["issued_us"]

    if not is_integer(issued) or issued <= DateTime.to_unix(at, :microsecond),
      do: :terminal_signed_out
  end

  defp terminal_signed_out(_client, _grant, _person), do: nil

  # The person a grant names, while they exist; whether they may still be issued anything is
  # decided under the lock.
  defp person(subject) do
    case Repo.get(Person, subject) do
      %Person{} = person -> {:ok, person}
      nil -> {:error, :subject_unavailable}
    end
  end

  # D-66, D-89: the client's absolute limit, from the person's sign-in at EHOS.
  defp within_limit(client, auth_time) when is_integer(auth_time) do
    if Clock.unix_now() - auth_time < Client.limits(client).absolute,
      do: :ok,
      else: {:error, :sign_in_expired}
  end

  defp within_limit(_client, _auth_time), do: {:error, :sign_in_expired}

  # A refresh token lives the client's idle limit unused, and never past its absolute limit.
  defp refresh_ttl(client, auth_time) do
    %{absolute: absolute, idle: idle} = Client.limits(client)
    left = auth_time + absolute - Clock.unix_now()
    max(1, min(idle, left))
  end

  defp found({:ok, record}), do: {:ok, record}
  defp found(:error), do: {:error, :unknown_refresh_token}

  # D-66: no at_hash, which oidcc cannot digest under alg Ed25519.
  # D-80: the claims of the granted scopes, read from the person now, as userinfo answers them.
  # D-214: an assistant is an OAuth client, and gets none.
  defp id_token(%Client{kind: :assistant}, _person, _claims, _scopes), do: {:ok, nil}

  defp id_token(client, person, claims, scopes) do
    opts =
      [auth_time: claims["auth_time"], sid: claims["sid"]]
      |> then(&if claims["nonce"], do: Keyword.put(&1, :nonce, claims["nonce"]), else: &1)
      |> Keyword.put(:extra_claims, SignIn.identity_claims(person, scopes))

    # Each one, at the code exchange or a renewal, lives as long as the credential beside it.
    IDToken.mint(
      SignIn.attesto_config(),
      person.id,
      client.client_id,
      [lifetime: Credentials.lifetime_seconds(), now: Clock.unix_now()] ++ opts
    )
  end

  defp response(issued, refresh_token, id_token, scopes) do
    %{
      "access_token" => issued.token,
      "token_type" => "Bearer",
      "expires_in" => Credentials.lifetime_seconds(),
      "refresh_token" => refresh_token,
      "scope" => Enum.join(scopes, " ")
    }
    |> then(&if id_token, do: Map.put(&1, "id_token", id_token), else: &1)
  end

  defp invalid_grant(reason) when is_binary(reason), do: {:error, 400, "invalid_grant", reason}

  defp invalid_grant(reason) when is_atom(reason),
    do: {:error, 400, "invalid_grant", reason |> Atom.to_string() |> String.replace("_", " ")}

  defp invalid_grant(_reason), do: {:error, 400, "invalid_grant", "the grant is invalid"}
end
