defmodule Ehos.SignIn.PersonExchange do
  @moduledoc """
  Exchanges a signed-in person's credential, presented by their application's workload, for one
  to grant a role through it (D-112): RFC 8693 token exchange at `/oauth/token`, beside the
  deployment identity's, told apart from it by `subject_token_type`.

  The workload's client authenticates as at its sign-in, with `private_key_jwt`
  (`Ehos.SignIn.Token`); the terminal may not exchange. The request names `subject_token`, the
  person's credential, with `subject_token_type=urn:ietf:params:oauth:token-type:access_token`,
  `audience=ehos`, and no `scope`. It is issued when:

  1. the subject token verifies for the client's own application and environment, and names the
     client as its `client_id`: a credential that client's sign-in got;
  2. its person exists and is not disabled;
  3. the version in force there gives a role bound to the person there by hand a grant rule,
     `may_grant`: a role binding made from an environment template's role entry is no rule to
     grant by (D-161, rule 5).

  The second and third are decided under the role bindings' lock, shared. The credential
  (`Ehos.Credentials.issue_for_grant/4`) names the person as `sub` and the workload as `act`, lives
  a minute at most and never past the subject token, and is admitted by EHOS's API only on the
  routes that grant a role under a rule (`EhosWeb.Plugs.APIAuth`).

  An exchange is counted once its client has authenticated and may exchange, before the request
  is checked further. Its subject token is verified first, once, and decides what it is
  counted against: one that verifies as in the first condition, against the person it names,
  apart from every other person's and from the client's own requests, and against a ceiling of
  all its persons' together (`Ehos.SignIn.Token`); any other, expired or another client's
  included, against the client, as its client credentials grant is. Only a workload holding the
  client's key can send a subject token that does not verify, so it spends only its own client's
  allowance.

  Every exchange whose subject token has been checked is a `credential.exchange` row in the
  application's and environment's scope: the person's, naming the workload, once the token names
  one; the workload's otherwise. A request malformed before that is answered and not recorded.
  Every refusal of the token or the person answers `invalid_grant` with no detail.
  """

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Clock
  alias Ehos.Credentials
  alias Ehos.Repo
  alias Ehos.RoleBindings
  alias Ehos.SignIn.Client
  alias Ehos.Workloads

  @access_token "urn:ietf:params:oauth:token-type:access_token"
  @action "credential.exchange"
  # A subject token with less left than this is refused as expired: the credential would expire
  # before it could be used, the lock it waits under included.
  @least_remaining_seconds 5

  @doc "The `subject_token_type` of a person's exchange: an access token, EHOS's credential."
  @spec subject_token_type() :: String.t()
  def subject_token_type, do: @access_token

  @doc """
  Serves a person's exchange for the authenticated `client`, its form's parameters as `params`, as
  `Ehos.SignIn.Token` answers: the body, or the status and OAuth error. `within_rate` counts the
  request against `{:person, id}` or `:client`, or answers `slow_down`.

  A client that may not exchange at all, the terminal or one with no application of its own, is
  told so before it is counted, never `slow_down`.
  """
  @spec exchange(
          Client.t(),
          map(),
          ({:person, String.t()} | :client -> :ok | Ehos.SignIn.Token.response())
        ) ::
          Ehos.SignIn.Token.response()
  def exchange(%Client{} = client, params, within_rate) do
    with :ok <- eligible(client),
         verified = verified(params["subject_token"], client),
         :ok <- within_rate.(counted_against(client, verified)),
         :ok <- request(params),
         {:ok, target} <- target(client.own) do
      decided(client, target, verified)
    end
  end

  defp eligible(%Client{kind: :terminal}),
    do: {:error, 400, "unauthorized_client", "the terminal exchanges no credential"}

  defp eligible(%Client{own: own}) when is_binary(own), do: :ok

  defp eligible(%Client{}),
    do: {:error, 400, "unauthorized_client", "this client is no application's"}

  # The subject token, verified once for the client's own audience: what it is counted by, and what
  # is checked after.
  defp verified(token, client) when is_binary(token), do: Credentials.verify(token, client.own)
  defp verified(_token, _client), do: {:error, :malformed}

  # #777: the person a credential this client's sign-in got names, or, naming none EHOS can trust,
  # the client.
  defp counted_against(
         %Client{client_id: client_id},
         {:ok, %{"client_id" => client_id, "sub" => sub}}
       )
       when is_binary(sub),
       do: {:person, sub}

  defp counted_against(_client, _unverified), do: :client

  ## The request

  defp request(params) do
    cond do
      not is_binary(params["subject_token"]) ->
        {:error, 400, "invalid_request", "subject_token is required"}

      params["audience"] != Credentials.ehos_audience() ->
        {:error, 400, "invalid_target", "audience must be #{Credentials.ehos_audience()}"}

      Map.has_key?(params, "scope") ->
        {:error, 400, "invalid_scope", "a person's exchange takes no scope"}

      Map.has_key?(params, "resource") ->
        {:error, 400, "invalid_target", "a person's exchange takes no resource"}

      params["requested_token_type"] not in [nil, @access_token] ->
        {:error, 400, "invalid_request", "only an access token is issued"}

      Enum.any?(~w(actor_token actor_token_type), &Map.has_key?(params, &1)) ->
        {:error, 400, "invalid_request", "the client is the actor; no actor_token is taken"}

      true ->
        :ok
    end
  end

  # The client's own application and environment, as its deployment names them.
  defp target(own) do
    case Credentials.audience_target(own) do
      {:ok, {application, environment}} ->
        {:ok, {application, environment}}

      :error ->
        {:error, 400, "unauthorized_client", "this client's environment is gone"}
    end
  end

  ## The decision

  defp decided(client, {application, environment} = target, verified) do
    # Made by its deployment's decision; one deployed before D-81's step 6 is made here, once.
    {:ok, workload} =
      Repo.transact(fn -> {:ok, Workloads.ensure!(application.id, environment.id)} end)

    entry = [
      scope: Credentials.audience_scope(target),
      details: %{"client_id" => client.client_id}
    ]

    with {:ok, claims} <- subject(verified, client, workload, entry),
         {:ok, person} <- named_person(claims, workload, entry) do
      issue(person, workload, client, target, claims, entry)
    end
  end

  # The credential its client's sign-in got for the person: EHOS's, for the client's own audience,
  # naming the client. Anything else is the workload's refusal, as it names no person EHOS checked.
  defp subject(verified, client, workload, entry) do
    case verified do
      {:ok, %{"client_id" => client_id} = claims} when client_id == client.client_id ->
        {:ok, claims}

      {:ok, _another_clients} ->
        refused(Scope.workload(workload), :another_client, entry)

      {:error, reason} ->
        refused(Scope.workload(workload), reason, entry)
    end
  end

  defp named_person(%{"sub" => id}, workload, entry) do
    case Ecto.UUID.cast(id) do
      {:ok, id} ->
        existing_person(id, workload, entry)

      :error ->
        refused(Scope.workload(workload), :unknown_principal, entry)
    end
  end

  defp existing_person(id, workload, entry) do
    case Accounts.get_person(id) do
      %Person{} = person -> {:ok, person}
      nil -> refused(Scope.workload(workload), :unknown_principal, entry)
    end
  end

  defp issue(person, workload, client, {application, environment}, claims, entry) do
    scope = Scope.presented(person, workload)
    entry = Keyword.put(entry, :subject_id, person.id)

    result =
      Audit.decide(scope, @action, entry, fn ->
        :ok = Authority.lock_bindings(:shared)
        person = Repo.get(Person, person.id)

        cond do
          is_nil(person) ->
            {:error, :unknown_principal}

          not is_nil(person.disabled_at) ->
            {:error, :disabled}

          not grants?(person, application.id, environment.id) ->
            {:error, :no_grant_rule}

          claims["exp"] - Clock.unix_now() < @least_remaining_seconds ->
            {:error, :expired}

          true ->
            issued =
              Credentials.issue_for_grant(person, workload, client.client_id, claims["exp"])

            {:ok, issued, details: %{"credential_jti" => issued.jti}}
        end
      end)

    case result do
      {:ok, issued} ->
        {:ok,
         %{
           "access_token" => issued.token,
           "issued_token_type" => @access_token,
           "token_type" => "Bearer",
           "expires_in" => issued.lifetime
         }}

      {:error, _reason} ->
        invalid_grant()
    end
  end

  # D-112: a role bound to the person there whose rule, in the version in force, names a role;
  # bound by hand, not from an environment template (D-161, rule 5).
  defp grants?(person, application_id, environment_id) do
    held = RoleBindings.rule_roles(person, application_id, environment_id)

    case Applications.in_force_authority(application_id, environment_id) do
      %{"roles" => roles} ->
        Enum.any?(roles, &(&1["name"] in held and Map.get(&1, "may_grant", []) != []))

      nil ->
        false
    end
  end

  defp refused(scope, reason, entry) do
    _ = Audit.refused(scope, @action, reason, entry)
    invalid_grant()
  end

  defp invalid_grant,
    do: {:error, 400, "invalid_grant", "the credential cannot be exchanged"}
end
