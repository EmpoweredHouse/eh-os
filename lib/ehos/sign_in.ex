defmodule Ehos.SignIn do
  @moduledoc """
  EHOS as an OpenID Connect provider for the workloads it deploys that serve pages (D-64, as
  amended by D-66): the decisions behind the endpoints, on the protocol core of `attesto`, whose
  stores are EHOS's tables.

  **The authorization endpoint.** `authorize/2` decides a request against the console's sign-in:

  - its client is one `Ehos.SignIn.Clients` knows, and its `redirect_uri` is that client's one
    address, compared as an exact string; otherwise EHOS shows its own page and redirects nowhere;
  - the code flow only, with PKCE (`S256`), `state` and `nonce` required, the one scope `openid`,
    the default response mode, and no request objects;
  - the **granted set** is the client's own application and the applications the request names as
    `resource` (RFC 8707), each one the client may get credentials for; any other is
    `invalid_target`, recorded;
  - the person signs in at EHOS when nobody is signed in, when `prompt=login` asks it, and when the
    sign-in is past `max_age` or past the absolute limit of twelve hours from `auth_time` (D-66);
    so a fresh code never extends a sign-in;
  - a person with no role in any application of the granted set is refused, on EHOS's page, or
    sent back `access_denied` when the request asked `prompt=none`, and the refusal is recorded
    (FM-16, FM-21); otherwise a code is issued, recorded in the same transaction, and the response
    carries `iss` (RFC 9207).
  """

  alias Attesto.AuthorizationCode
  alias Attesto.AuthorizationRequest
  alias Attesto.ResourceIndicator
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Credentials
  alias Ehos.SignIn.{Client, Clients, CodeStore, Token}

  # RFC 6749 §4.1.2 recommends at most ten minutes; a browser returns within seconds.
  @code_ttl_seconds 60
  # D-66: a sign-in's absolute limit, from the person's sign-in at EHOS.
  @absolute_limit_seconds 12 * 60 * 60
  # What a refusal's row keeps of the resources a request named (D-46): a request can name many.
  @recorded_resources 8

  @typedoc "Why a request is refused on EHOS's own page, without redirecting."
  @type refusal :: :unknown_client | :invalid_redirect_uri | :no_role

  @typedoc """
  What the authorization endpoint does with a request:

  - `{:redirect, url}`: to the client's redirect URI, with a code or an error;
  - `{:sign_in, why}`: the person signs in at EHOS (`:required`) or again (`:again`), then the
    request is made again, without what that sign-in satisfied (`EhosWeb.SignInController`);
  - `{:refused, refusal}`: EHOS's page says why, and nothing is redirected.
  """
  @type outcome ::
          {:redirect, String.t()}
          | {:sign_in, :required | :again}
          | {:refused, refusal()}

  @doc "A sign-in's absolute limit, in seconds, from `auth_time` (D-66): twelve hours."
  @spec absolute_limit_seconds() :: pos_integer()
  def absolute_limit_seconds, do: @absolute_limit_seconds

  ## Discovery

  @doc """
  The OpenID Provider Metadata, for `GET /.well-known/openid-configuration` (D-64): what EHOS
  serves, and nothing it does not. `issuer` and `jwks_uri` come from the function
  `/.well-known/ehos-issuer` takes them from, so the two documents cannot disagree.
  """
  @spec discovery() :: map()
  def discovery do
    issuer = Credentials.issuer()
    {method, algs} = Token.authentication()

    Map.merge(Credentials.published(), %{
      "authorization_endpoint" => issuer <> "/oauth/authorize",
      "token_endpoint" => issuer <> Token.path(),
      "userinfo_endpoint" => issuer <> "/oauth/userinfo",
      "response_types_supported" => ["code"],
      "response_modes_supported" => ["query"],
      "grant_types_supported" => ["authorization_code", "refresh_token"],
      "subject_types_supported" => ["public"],
      # D-64: Ed25519 only; RFC 9864's name, as the JWKS and credentials say (D-66).
      "id_token_signing_alg_values_supported" => ["Ed25519"],
      "token_endpoint_auth_methods_supported" => [method],
      "token_endpoint_auth_signing_alg_values_supported" => algs,
      "scopes_supported" => ["openid"],
      "claims_supported" => ["sub", "iss", "aud", "exp", "iat", "auth_time", "nonce"],
      "code_challenge_methods_supported" => ["S256"],
      "authorization_response_iss_parameter_supported" => true,
      "request_parameter_supported" => false,
      "request_uri_parameter_supported" => false,
      "claims_parameter_supported" => false
    })
  end

  ## The token endpoint

  @doc "Serves a token request (`Ehos.SignIn.Token`)."
  @spec token(map()) :: Token.response()
  defdelegate token(params), to: Token

  ## The userinfo endpoint

  @doc """
  What the userinfo endpoint says of the holder of `access_token`: only `sub`, since the one scope
  is `openid`. The token must be a credential sign-in issued, one naming its `client_id`, still
  valid for the audience it names.
  """
  @spec userinfo(String.t() | nil) :: {:ok, map()} | :error
  def userinfo(access_token) when is_binary(access_token) do
    with {:ok, %{"aud" => audience, "client_id" => client_id}}
         when is_binary(audience) and is_binary(client_id) <- Joken.peek_claims(access_token),
         {:ok, claims} <- Credentials.verify(access_token, audience) do
      {:ok, %{"sub" => claims["sub"]}}
    else
      _invalid -> :error
    end
  end

  def userinfo(_access_token), do: :error

  ## The authorization endpoint

  @doc """
  Decides an authorization request, `params` as the query or form sent them, for whoever `scope`
  says is signed in at EHOS.
  """
  @spec authorize(map(), Scope.t() | nil) :: outcome()
  def authorize(params, scope) when is_map(params) do
    with {:ok, client} <- known_client(params),
         {:ok, request} <- validate(client, params),
         :ok <- supported(request, params),
         {:ok, granted} <- granted_set(scope, client, request) do
      decide(scope, client, request, granted)
    else
      {:redirect, _url} = redirect -> redirect
      {:refused, _refusal} = refused -> refused
    end
  end

  defp known_client(params) do
    case Clients.fetch(params["client_id"]) do
      {:ok, %Client{} = client} -> {:ok, client}
      :error -> {:refused, :unknown_client}
    end
  end

  # Request objects are refused by name below, once the redirect URI is trusted, so attesto is not
  # asked to verify one.
  defp validate(client, params) do
    params
    |> Map.drop(["request", "request_uri"])
    |> AuthorizationRequest.validate(
      registered_redirect_uris: [client.redirect_uri],
      require_pkce: true,
      require_nonce: true
    )
    |> case do
      {:ok, request} ->
        {:ok, request}

      {:error, {:direct, _reason}} ->
        {:refused, :invalid_redirect_uri}

      {:error, {:redirect, error}} ->
        {:redirect,
         error_url(error.redirect_uri, error.error, error.error_description, error.state)}
    end
  end

  # What attesto accepts and EHOS does not offer (D-64): request objects (OpenID Connect Core
  # §6.1 names their errors), response modes other than the query, a scope beyond `openid`, and a
  # request without `state`. And `prompt=none` with anything else, which OpenID Connect Core
  # §3.1.2.1 refuses. `consent` and `select_account` ask nothing of EHOS, which has no consent
  # screen and one person per session.
  defp supported(request, params) do
    cond do
      Map.has_key?(params, "request") ->
        refuse(request, "request_not_supported", "request objects are not supported")

      Map.has_key?(params, "request_uri") ->
        refuse(request, "request_uri_not_supported", "request_uri is not supported")

      request.response_mode not in [nil, "query"] ->
        refuse(request, "invalid_request", "the one response mode is query")

      request.scope != ["openid"] ->
        refuse(request, "invalid_scope", "the one scope is openid")

      request.state in [nil, ""] ->
        refuse(request, "invalid_request", "state is required")

      "none" in request.prompt and request.prompt != ["none"] ->
        refuse(request, "invalid_request", "prompt=none stands alone")

      true ->
        :ok
    end
  end

  # D-64: the client's own application, and each application the request names that the client
  # may get credentials for, as audiences, in that order. A name outside them is refused and
  # recorded.
  defp granted_set(scope, client, request) do
    case ResourceIndicator.authorize(request.resource, Map.keys(client.resources)) do
      {:ok, addresses} ->
        named = Enum.map(addresses, &Map.fetch!(client.resources, &1))
        {:ok, Enum.uniq(List.wrap(client.own) ++ named)}

      {:error, :invalid_target} ->
        _ =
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
  end

  defp decide(scope, client, request, granted) do
    now = System.os_time(:second)
    person = signed_in(scope)
    none? = "none" in request.prompt

    cond do
      is_nil(person) or "login" in request.prompt ->
        if none?,
          do: refuse(request, "login_required", "nobody is signed in"),
          else: {:sign_in, :required}

      past_limit?(person, request.max_age, now) ->
        if none?, do: refuse(request, "login_required", "sign in again"), else: {:sign_in, :again}

      true ->
        issue_code(scope, person, client, request, granted, none?)
    end
  end

  defp signed_in(%Scope{person: %Person{disabled_at: nil} = person}), do: person
  defp signed_in(_scope), do: nil

  # D-64: the absolute limit runs from the person's sign-in at EHOS, whatever the client asks;
  # `max_age` can only shorten it.
  # A session that does not say when its person signed in is past every limit.
  defp past_limit?(person, max_age, now) do
    case auth_time(person) do
      nil ->
        true

      auth_time ->
        age = now - auth_time
        age >= @absolute_limit_seconds or (is_integer(max_age) and age > max_age)
    end
  end

  # A session token keeps the time its person signed in, through every reissue: that is auth_time.
  defp auth_time(%Person{authenticated_at: %DateTime{} = at}), do: DateTime.to_unix(at)
  defp auth_time(_person), do: nil

  # D-64, D-47: who may sign in is decided under the lock every change to role bindings holds,
  # shared with other sign-ins, so a binding removed meanwhile cannot still yield a code; the code
  # and the allowed row commit together. Nothing encloses this transaction, so a refusal's row is
  # kept after it rolls back.
  defp issue_code(scope, person, client, request, granted, none?) do
    about = [
      subject_id: person.id,
      details: %{"client_id" => client.client_id, "granted" => granted}
    ]

    result =
      Audit.decide(scope, "sign_in.authorize", about ++ client_scope(client), fn ->
        :ok = Authority.lock_bindings(:shared)
        code_for(person, client, request, granted)
      end)

    case result do
      {:ok, code} ->
        # Outside the transaction, so the rows it deletes are not locked until it commits.
        :ok = CodeStore.prune()

        {:redirect,
         append(request.redirect_uri, code: code, state: request.state, iss: Credentials.issuer())}

      # OpenID Connect Core §3.1.2.6: a request that may show nothing is answered, not shown a page.
      {:error, :no_role} when none? ->
        refuse(request, "access_denied", "no role in any application of the request")

      {:error, :no_role} ->
        {:refused, :no_role}

      # attesto keeps a code's context only as portable JSON. EhosWeb.StorableText refuses U+0000
      # before it reaches here; anything else attesto refuses is answered, not raised.
      {:error, _unkept} ->
        refuse(request, "invalid_request", "the request cannot be kept")
    end
  end

  defp code_for(person, client, request, granted) do
    with true <- Enum.any?(granted, &Credentials.capable?(person, &1)) || {:error, :no_role},
         {:ok, code} <-
           AuthorizationCode.issue(CodeStore, code_context(person, client, request, granted),
             ttl: @code_ttl_seconds
           ) do
      {:ok, code, []}
    end
  end

  defp code_context(person, client, request, granted) do
    %{
      client_id: client.client_id,
      redirect_uri: request.redirect_uri,
      code_challenge: request.code_challenge,
      code_challenge_method: request.code_challenge_method,
      subject: person.id,
      scope: request.scope,
      resource: request.resource,
      claims: %{"nonce" => request.nonce, "auth_time" => auth_time(person), "granted" => granted}
    }
  end

  # A decision about a client is recorded in its own application's scope, so that whoever reads
  # that application's record sees it (D-39).
  defp client_scope(%Client{own: nil}), do: []

  defp client_scope(%Client{own: own}) do
    case Credentials.audience_scope(own) do
      {:ok, scope} -> [scope: scope]
      :error -> []
    end
  end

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
