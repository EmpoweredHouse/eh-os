defmodule Ehos.DeploymentIdentities.Exchange do
  @moduledoc """
  The exchange of a GitHub Actions token for a deployment identity's credential (D-110): RFC 8693
  token exchange at `/oauth/token`, `client_id=github-actions`, no client authentication.

  The request names `subject_token`, GitHub's token, with
  `subject_token_type=urn:ietf:params:oauth:token-type:id_token`, `audience=ehos`, and `resource`,
  the application's address in EHOS's API (`<EHOS>/api/v1/applications/<name>`), which says which
  of a repository's trusts is meant. The checks run in D-110's order, and nothing before the
  repository is known to be trusted touches the database:

  1. the token verifies (`Ehos.DeploymentIdentities.GitHubToken`);
  2. a trust in force names its repository (`Ehos.DeploymentIdentities.Trusted`);
  3. the trust is the one `resource` names, or the repository's only one;
  4. the trust accepts its ref, environment, protection and workflow;
  5. its event is `pull_request`, `push` or `workflow_dispatch`;
  6. it is used once, its issuer and `jti` kept until a minute past its expiry;
  7. its actor is a GitHub account linked to a person who is not disabled;
  8. that person holds `ehos.application.deploy` on the application.

  A refusal before step 3 is counted (`Ehos.DeploymentIdentities.Refusals`); from step 3 on, every
  exchange, accepted or refused, is a `deployment_identity.exchange` row in the application's
  scope, the trust its subject, with what the token said. Every refusal answers `invalid_grant`
  with no detail. From step 3, at most #{60} exchanges a minute per trusted repository are taken.
  """

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Credentials
  alias Ehos.DeploymentIdentities.{DeploymentIdentity, GitHubAccount, GitHubToken}
  alias Ehos.DeploymentIdentities.{Refusals, Trusted}
  alias Ehos.Repo
  alias Ehos.SignIn

  @grant_type "urn:ietf:params:oauth:grant-type:token-exchange"
  @id_token "urn:ietf:params:oauth:token-type:id_token"
  @access_token "urn:ietf:params:oauth:token-type:access_token"
  @client_id "github-actions"
  @events ["pull_request", "push", "workflow_dispatch"]
  @deploy "ehos.application.deploy"
  @action "deployment_identity.exchange"
  # A used token is kept a minute past its expiry, more than the leeway its expiry is read with.
  @kept_after_expiry_seconds 60
  @limit 60
  @window_ms 60_000

  @doc "RFC 8693's grant type."
  @spec grant_type() :: String.t()
  def grant_type, do: @grant_type

  @doc "The client a token exchange names: a name EHOS reserves, never a registered client."
  @spec client_id() :: String.t()
  def client_id, do: @client_id

  @doc """
  Serves a token exchange, its form's parameters as `params`, as `Ehos.SignIn.Token` answers:
  the body, or the status and OAuth error.
  """
  @spec exchange(map()) :: Ehos.SignIn.Token.response()
  def exchange(params) when is_map(params) do
    with :ok <- request(params),
         {:ok, claims} <- verified(params["subject_token"]),
         {:ok, identity, application} <- trust(claims, params["resource"]) do
      decided(identity, application, claims)
    end
  end

  ## The request

  defp request(params) do
    with :ok <- client(params), do: subject(params)
  end

  defp client(params) do
    cond do
      Enum.any?(
        ~w(client_assertion client_assertion_type client_secret),
        &Map.has_key?(params, &1)
      ) ->
        {:error, 401, "invalid_client", "a token exchange sends no client authentication"}

      params["client_id"] != @client_id ->
        {:error, 401, "invalid_client", "a token exchange names client_id #{@client_id}"}

      true ->
        :ok
    end
  end

  defp subject(params) do
    cond do
      not is_binary(params["subject_token"]) ->
        {:error, 400, "invalid_request", "subject_token is required"}

      params["subject_token_type"] != @id_token ->
        {:error, 400, "invalid_request", "subject_token_type must be #{@id_token}"}

      params["audience"] != Credentials.ehos_audience() ->
        {:error, 400, "invalid_target", "audience must be #{Credentials.ehos_audience()}"}

      params["requested_token_type"] not in [nil, @access_token] ->
        {:error, 400, "invalid_request", "only an access token is issued"}

      not (is_nil(params["resource"]) or is_binary(params["resource"])) ->
        {:error, 400, "invalid_target", "resource names one application"}

      true ->
        :ok
    end
  end

  ## Before the trust is known: counted, never a row each

  defp verified(token) do
    case GitHubToken.verify(token) do
      {:ok, claims} ->
        if Trusted.trusted?(claims.repository_id),
          do: {:ok, claims},
          else: counted(:no_trust, nil, claims.repository_id)

      {:error, reason, kid} ->
        counted(reason, kid, nil)
    end
  end

  defp counted(reason, kid, repository_id) do
    :ok = Refusals.count(reason, kid, repository_id)
    refused()
  end

  defp refused, do: {:error, 400, "invalid_grant", "the token was not accepted"}

  ## From the trust on: a row each

  # The repository's trusts in force, and the one `resource` names, or its only one.
  defp trust(claims, resource) do
    trusts =
      Repo.all(
        from d in DeploymentIdentity,
          join: a in assoc(d, :application),
          where: d.repository_id == ^claims.repository_id and is_nil(d.removed_at),
          select: {d, a}
      )

    case {trusts, named(resource)} do
      {[], _named} ->
        counted(:no_trust, nil, claims.repository_id)

      {[{identity, application}], nil} ->
        within_rate(identity, application, claims)

      {_several, nil} ->
        {identity, application} = hd(trusts)
        refuse(identity, application, claims, :ambiguous_application, nil)

      {_trusts, name} ->
        trusts
        |> Enum.find(fn {_identity, application} -> application.name == name end)
        |> named_trust(claims)
    end
  end

  defp named_trust({identity, application}, claims),
    do: within_rate(identity, application, claims)

  defp named_trust(nil, claims), do: counted(:no_trust, nil, claims.repository_id)

  # `<EHOS>/api/v1/applications/<name>`, its name; anything else names none.
  defp named(nil), do: nil

  defp named(resource) do
    prefix = Credentials.issuer() <> "/api/v1/applications/"

    case String.split_at(resource, String.length(prefix)) do
      {^prefix, name} -> if Applications.name?(name), do: name, else: :none
      _other -> :none
    end
  end

  defp within_rate(identity, application, claims) do
    case Ehos.RateLimit.hit("exchange:#{claims.repository_id}", @window_ms, @limit) do
      {:allow, _count} ->
        {:ok, identity, application}

      {:deny, _retry_after_ms} ->
        _ = refuse(identity, application, claims, :rate_limited, nil)
        {:error, 429, "slow_down", "too many token exchanges for this repository"}
    end
  end

  defp decided(identity, application, claims) do
    with :ok <- accepted(identity, claims),
         :ok <- event(claims),
         :ok <- once(claims),
         {:ok, person} <- linked(claims) do
      issued(identity, application, person, claims)
    else
      {:error, reason} ->
        refuse(identity, application, claims, reason, linked_person(claims))
    end
  end

  # D-110, "A trust": each of what a trust names only narrows the refs it accepts.
  defp accepted(%DeploymentIdentity{} = trust, claims) do
    cond do
      not Enum.any?(trust.refs, &ref_matches?(&1, claims.ref)) ->
        {:error, :ref_not_accepted}

      trust.environments != [] and
          not Enum.any?(trust.environments, &same_environment?(&1, claims.environment)) ->
        {:error, :environment_not_accepted}

      trust.ref_protected and not claims.ref_protected ->
        {:error, :ref_not_protected}

      trust.workflow && workflow(claims) != trust.workflow ->
        {:error, :workflow_not_accepted}

      true ->
        :ok
    end
  end

  @doc """
  Whether `ref` matches `pattern`, segment by segment and byte for byte, `*` matching one whole
  segment, as GitHub's refs are compared exactly.
  """
  @spec ref_matches?(String.t(), String.t()) :: boolean()
  def ref_matches?(pattern, ref) do
    pattern = String.split(pattern, "/")
    ref = String.split(ref, "/")

    length(pattern) == length(ref) and
      Enum.all?(Enum.zip(pattern, ref), fn {wanted, given} ->
        wanted == given or (wanted == "*" and given != "")
      end)
  end

  # GitHub compares environments' names regardless of case.
  defp same_environment?(_name, nil), do: false
  defp same_environment?(name, given), do: String.downcase(name) == String.downcase(given)

  # `job_workflow_ref` is `<owner/name>/<path>@<ref>`: the path, when the workflow is the
  # repository's own, and nil for one called from elsewhere.
  defp workflow(%{repository: repository, job_workflow_ref: ref}) do
    case String.split(ref, "@", parts: 2) do
      [called, _ref] -> own_path(called, repository <> "/")
      _no_ref -> nil
    end
  end

  defp own_path(called, prefix) do
    if String.starts_with?(called, prefix),
      do: binary_part(called, byte_size(prefix), byte_size(called) - byte_size(prefix))
  end

  defp event(%{event_name: event}) when event in @events, do: :ok
  defp event(_claims), do: {:error, :event_refused}

  # D-110: a token is exchanged once, on every node, as a client's assertion is used once (D-64).
  defp once(claims) do
    case Repo.insert_all(
           SignIn.ClientAssertion,
           [%{client_id: GitHubToken.issuer(), jti: claims.jti, expires_at: claims.exp}],
           on_conflict: :nothing
         ) do
      {1, _rows} -> :ok
      {0, _rows} -> {:error, :replayed}
    end
  end

  @doc """
  How long past its expiry a used token's `jti` is kept: pruned with the clients' assertions by
  `Ehos.SignIn.Token.prune_client_assertions/0`, whose margin is the same minute.
  """
  @spec kept_after_expiry_seconds() :: pos_integer()
  def kept_after_expiry_seconds, do: @kept_after_expiry_seconds

  defp linked(claims) do
    case linked_person(claims) do
      %Person{disabled_at: nil} = person -> {:ok, person}
      %Person{} -> {:error, :actor_not_permitted}
      nil -> {:error, :actor_unknown}
    end
  end

  defp linked_person(claims) do
    Repo.one(
      from g in GitHubAccount,
        join: p in assoc(g, :person),
        where:
          g.github_id == ^claims.actor_id and not is_nil(g.confirmed_at) and
            is_nil(g.removed_at),
        select: p
    )
  end

  # Decided under D-47's lock, shared, as a credential is: the person's bindings cannot change
  # while the credential is issued.
  defp issued(identity, application, person, claims) do
    scope = Scope.deployment_identity(identity, person)

    entry = [
      capability: @deploy,
      scope: {:application, application.id},
      subject_id: identity.id,
      details: described(claims)
    ]

    result =
      Audit.decide(scope, @action, entry, fn ->
        :ok = Authority.lock_bindings(:shared)

        if Authority.allowed?(person, @deploy, {:application, application.id}) do
          issued = Credentials.issue_for_deployment_identity(identity, person)

          {:ok, issued, details: %{"person" => person.id, "credential_jti" => issued.jti}}
        else
          {:error, :actor_not_permitted, details: %{"person" => person.id}}
        end
      end)

    case result do
      {:ok, issued} ->
        {:ok,
         %{
           "access_token" => issued.token,
           "issued_token_type" => @access_token,
           "token_type" => "Bearer",
           "expires_in" => Credentials.lifetime_seconds()
         }}

      {:error, _reason} ->
        refused()
    end
  end

  defp refuse(identity, application, claims, reason, person) do
    details =
      claims
      |> described()
      |> Map.merge(if person, do: %{"person" => person.id}, else: %{})

    _ =
      Audit.refused(Scope.deployment_identity(identity, person), @action, reason,
        capability: @deploy,
        scope: {:application, application.id},
        subject_id: identity.id,
        details: details
      )

    refused()
  end

  # What a row keeps of a token: each claim GitHubToken bounded and checked.
  defp described(claims) do
    %{
      "repository" => claims.repository,
      "repository_id" => claims.repository_id,
      "repository_owner_id" => claims.repository_owner_id,
      "ref" => claims.ref,
      "ref_protected" => claims.ref_protected,
      "event_name" => claims.event_name,
      "environment" => claims.environment,
      "job_workflow_ref" => claims.job_workflow_ref,
      "sha" => claims.sha,
      "run_id" => claims.run_id,
      "run_attempt" => claims.run_attempt,
      "actor" => claims.actor,
      "actor_id" => claims.actor_id,
      "github_jti" => claims.jti
    }
  end
end
