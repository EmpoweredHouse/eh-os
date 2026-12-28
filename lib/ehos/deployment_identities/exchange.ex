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
  6. it is used once, its issuer and `jti` kept until two minutes past its expiry;
  7. its actor is a GitHub account linked to a person (`actor_unknown` otherwise), who is not
     disabled (`actor_not_permitted` otherwise);
  8. that person holds `ehos.application.deploy` on the application.

  A refusal before step 3 is counted (`Ehos.DeploymentIdentities.Refusals`); from step 3 on, every
  exchange, accepted or refused, is a `deployment_identity.exchange` row in the application's
  scope, the trust its subject, with what the token said. Every refusal answers `invalid_grant`
  with no detail, but `actor_unknown`, which says how to link the account (D-222). From step 3,
  at most 60 exchanges a minute per trusted repository are taken, by default; past them the
  answer is 429 `slow_down`, as for the token endpoint's other grants, and at most one a minute
  per repository on each node is a row, the rest counted.
  """

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Credentials
  alias Ehos.DeploymentIdentities.{DeploymentIdentity, GitHubAccount, GitHubApp, GitHubToken}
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
  @limit 60
  @window_ms 60_000
  @unlinked_window_ms :timer.minutes(10)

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

  # D-222: a token that passed every other check is refused for its actor alone, so the answer
  # says what to do, which tells its holder only what the run already knows. RFC 6749 allows no
  # quotation mark or backslash in it.
  defp refused(:actor_unknown) do
    case GitHubApp.current().app() do
      %GitHubApp{} ->
        {:error, 400, "invalid_grant",
         "the GitHub account that started this run is linked to no person in EHOS. " <>
           "Link it in the console, on the GitHub accounts page, or run ehosctl github link"}

      :none ->
        {:error, 400, "invalid_grant",
         "the GitHub account that started this run is linked to no person in EHOS, and this " <>
           "installation has no GitHub App to link it. Ask the installation administrator " <>
           "to run ehosctl upgrade --github-app"}
    end
  end

  defp refused(_reason), do: refused()

  ## From the trust on: a row each, within the repository's limit

  # The repository's trusts in force, by both its ids, so a repository transferred to another
  # owner, which keeps its id, is a stranger (D-110, "A trust").
  defp trust(claims, resource) do
    trusts =
      Repo.all(
        from d in DeploymentIdentity,
          join: a in assoc(d, :application),
          where:
            d.repository_id == ^claims.repository_id and
              d.repository_owner_id == ^claims.repository_owner_id and is_nil(d.removed_at),
          order_by: [a.name, d.id],
          select: {d, a}
      )

    with {:ok, trusts} <- known(trusts, claims),
         :ok <- within_rate(trusts, claims) do
      named_trust(trusts, named(resource), claims)
    end
  end

  defp known([], claims), do: counted(:no_trust, nil, claims.repository_id)
  defp known(trusts, _claims), do: {:ok, trusts}

  defp named_trust([{identity, application}], nil, _claims), do: {:ok, identity, application}

  # Every application that trusts the repository sees that a request named none of them.
  defp named_trust(trusts, nil, claims) do
    for {identity, application} <- trusts,
        do: _ = refuse(identity, application, claims, :ambiguous_application, nil)

    refused()
  end

  defp named_trust(trusts, name, claims) do
    case Enum.find(trusts, fn {_identity, application} -> application.name == name end) do
      {identity, application} -> {:ok, identity, application}
      nil -> counted(:no_trust, nil, claims.repository_id)
    end
  end

  # `<EHOS>/api/v1/applications/<name>`, its name; anything else names none.
  defp named(nil), do: nil

  defp named(resource) do
    prefix = Credentials.issuer() <> "/api/v1/applications/"

    case resource do
      ^prefix <> name -> if Applications.name?(name), do: name, else: :none
      _other -> :none
    end
  end

  # From step 3, every request of a trusted repository counts, refused or not; past the limit, at
  # most one refusal a minute is a row, and the rest are counted, so a loop writes no row each.
  defp within_rate([{identity, application} | _] = _trusts, claims) do
    rate_limit = Ehos.RateLimit.current()

    case rate_limit.hit("exchange:#{claims.repository_id}", @window_ms, @limit, 1) do
      {:allow, _count} ->
        :ok

      {:deny, retry_after_ms} ->
        _ = rate_limited(rate_limit, identity, application, claims)
        {:slow_down, "too many token exchanges for this repository", retry_after_ms}
    end
  end

  defp rate_limited(rate_limit, identity, application, claims) do
    case rate_limit.hit("exchange_limited:#{claims.repository_id}", @window_ms, 1, 1) do
      {:allow, _count} -> refuse(identity, application, claims, :rate_limited, nil)
      {:deny, _retry_after_ms} -> Refusals.count(:rate_limited, nil, claims.repository_id)
    end
  end

  defp decided(identity, application, claims) do
    person = linked_person(claims)

    with :ok <- accepted(identity, claims),
         :ok <- event(claims),
         :ok <- once(claims),
         :ok <- linked(person) do
      issued(identity, application, person, claims)
    else
      {:error, :actor_unknown} -> unlinked(identity, application, claims)
      {:error, reason} -> refuse(identity, application, claims, reason, person)
    end
  end

  # A run of an account linked to nobody: at most one a repository and account each ten minutes is
  # a row, the rest counted, so a loop of one account's runs does not fill the record.
  defp unlinked(identity, application, claims) do
    key = "exchange_unlinked:#{claims.repository_id}:#{claims.actor_id}"

    case Ehos.RateLimit.current().hit(key, @unlinked_window_ms, 1, 1) do
      {:allow, _count} ->
        refuse(identity, application, claims, :actor_unknown, nil)

      {:deny, _retry_after_ms} ->
        :ok = Refusals.count(:actor_unknown, nil, claims.repository_id)
        refused(:actor_unknown)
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

  # GitHub compares environments' names regardless of case, in ASCII, as the trust keeps them; a
  # character Unicode folds into an ASCII letter (the Kelvin sign) is not that letter.
  defp same_environment?(_name, nil), do: false

  defp same_environment?(name, given),
    do: String.downcase(name, :ascii) == String.downcase(given, :ascii)

  # `job_workflow_ref` is `<owner/name>/<path>@<ref>`: the path, when the workflow is the
  # repository's own, and nil for one called from elsewhere.
  defp workflow(%{repository: repository, job_workflow_ref: ref}) do
    case String.split(ref, "@", parts: 2) do
      [called, _ref] -> own_path(called, repository <> "/")
      _no_ref -> nil
    end
  end

  defp own_path(called, prefix) do
    case called do
      ^prefix <> path -> path
      _elsewhere -> nil
    end
  end

  defp event(%{event_name: event}) when event in @events, do: :ok
  defp event(_claims), do: {:error, :event_refused}

  # D-110: a token is exchanged once, on every node, as a client's assertion is used once (D-64).
  # Kept as if it expired a leeway later, so the pruner's minute past that is two minutes past
  # its own expiry: more than the leeway it is read with, and room for the nodes' clocks.
  defp once(claims) do
    kept_until = claims.exp + GitHubToken.leeway_seconds()

    case Repo.insert_all(
           SignIn.ClientAssertion,
           [%{client_id: GitHubToken.issuer(), jti: claims.jti, expires_at: kept_until}],
           on_conflict: :nothing
         ) do
      {1, _rows} -> :ok
      {0, _rows} -> {:error, :replayed}
    end
  end

  # D-110: a link confirmed and not removed, to a person who is not disabled. A person linked but
  # disabled is refused as not permitted, as "When the exchange is refused" says, so the refusal
  # names them and is no run to claim an account from; a bot is never linked.
  defp linked(%Person{disabled_at: nil}), do: :ok
  defp linked(%Person{}), do: {:error, :actor_not_permitted}
  defp linked(nil), do: {:error, :actor_unknown}

  defp linked_person(claims) do
    Repo.one(linked_query(claims.actor_id))
  end

  defp linked_query(actor_id) do
    from g in GitHubAccount,
      join: p in assoc(g, :person),
      where: g.github_id == ^actor_id and is_nil(g.removed_at),
      select: p
  end

  # Decided under D-47's lock, shared, as a credential is, with the trust and the link read again
  # and held, so a removal of either, or a change to the person's bindings, waits or is seen.
  defp issued(identity, application, person, claims) do
    scope = Scope.deployment_identity(identity, person)

    reaches = reaches(application, claims)

    entry = [
      capability: @deploy,
      scope: {:application, application.id},
      subject_id: identity.id,
      details:
        described(claims)
        |> Map.put("person", person.id)
        |> Map.put("reaches", reaches)
    ]

    result =
      Audit.decide(scope, @action, entry, fn ->
        :ok = Authority.lock_bindings(:shared)

        cond do
          not trust_held?(identity) ->
            {:error, :no_trust}

          not link_held?(person, claims) ->
            {:error, :actor_unknown}

          not Authority.allowed?(person, @deploy, {:application, application.id}) ->
            {:error, :actor_not_permitted}

          true ->
            issued =
              Credentials.issue_for_deployment_identity(
                identity.id,
                @client_id,
                person,
                claims.actor_id,
                reaches
              )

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
           "expires_in" => Credentials.lifetime_seconds()
         }}

      {:error, reason} ->
        refused(reason)
    end
  end

  # D-121: a pull request's run reaches only its own preview, `<application>-pr-<number>`, the name
  # D-114 and the template give it; any other ref reaches the application's previews (D-110). A
  # pull request's ref that says no number reaches no environment at all, rather than all of them.
  defp reaches(application, %{ref: "refs/pull/" <> rest}) do
    case Regex.run(~r/\A([1-9][0-9]{0,9})\/merge\z/, rest) do
      [_ref, number] -> "#{application.name}-pr-#{number}"
      nil -> ""
    end
  end

  defp reaches(_application, _claims), do: nil

  defp trust_held?(identity) do
    Repo.exists?(
      from d in DeploymentIdentity,
        where: d.id == ^identity.id and is_nil(d.removed_at),
        lock: "FOR SHARE"
    )
  end

  defp link_held?(person, claims) do
    Repo.exists?(
      from [g, p] in linked_query(claims.actor_id),
        where: p.id == ^person.id,
        lock: "FOR SHARE"
    )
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

    refused(reason)
  end

  # What a row keeps of a token: each claim GitHubToken checked, and cut to 255 bytes.
  defp described(claims) do
    %{
      "repository" => claims.repository,
      "repository_id" => claims.repository_id,
      "repository_owner_id" => claims.repository_owner_id,
      "ref" => cut(claims.ref),
      "ref_protected" => claims.ref_protected,
      "event_name" => cut(claims.event_name),
      "environment" => claims.environment && cut(claims.environment),
      "job_workflow_ref" => cut(claims.job_workflow_ref),
      "sha" => cut(claims.sha),
      "run_id" => claims.run_id,
      "run_attempt" => claims.run_attempt,
      "actor" => cut(claims.actor),
      "actor_id" => claims.actor_id,
      "github_jti" => cut(claims.jti)
    }
  end

  # At most 255 bytes, whole code points.
  defp cut(text) when byte_size(text) <= 255, do: text

  defp cut(text) do
    text
    |> String.codepoints()
    |> Enum.reduce_while("", fn point, kept ->
      if byte_size(kept) + byte_size(point) > 255,
        do: {:halt, kept},
        else: {:cont, kept <> point}
    end)
  end
end
