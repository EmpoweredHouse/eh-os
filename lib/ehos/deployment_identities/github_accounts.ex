defmodule Ehos.DeploymentIdentities.GitHubAccounts do
  @moduledoc """
  GitHub accounts linked to people (D-110, "Who a deployment is attributed to"): the runs an
  account starts are attributed to its person, and four eyes keeps them from approving what those
  runs put on trial.

  Linking takes two people, unless only one person may manage people, and nobody types an id or a
  login:

  1. **The person claims it** from one of their own refused runs: `claimable/1` lists the recent
     exchanges refused as `actor_unknown` in the applications the person may deploy, anywhere in
     them, each with the GitHub id and login GitHub signed and the run's repository, ref, event,
     commit and address, and the person picks theirs (`claim/2`). The claim keeps the run.
  2. **A people manager confirms it**, someone holding `ehos.people.manage` who is not that
     person, unless nobody else holds it (`confirm/3`, D-152), shown the run the claim was made
     from and whether someone else claims the same account; a login alone proves nothing, since
     its owner chose it. The confirmation names the exact claim and GitHub id, and is refused if
     the claim was withdrawn or another person has the account linked.
  3. **Either may remove it** (`remove/2`); the account's next run is refused.

  A bot's account (a login GitHub ends in `[bot]`) is never offered or linked: its runs are refused,
  as D-110 says. Only a confirmed link holds the account, so a claim cannot block a colleague's; a
  person claims an account once while the claim holds. Each step is recorded as
  `github_account.claim`, `.confirm` or `.remove`, with both principals; a confirmation records
  whether it was the person's own (`self_confirmed`).
  """

  import Ecto.Query

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Audit
  alias Ehos.Audit.Event
  alias Ehos.Authority
  alias Ehos.DeploymentIdentities.GitHubAccount
  alias Ehos.Repo

  @manage "ehos.people.manage"
  @deploy "ehos.application.deploy"
  # How far back a refused run may be claimed from, and how many accounts are offered.
  @claimable_days 7
  @claimable 20
  # PostgreSQL's bigint, which GitHub's ids fit.
  @max_id 9_223_372_036_854_775_807

  @typedoc "A refused run, as a person claims an account from it and a people manager is shown it."
  @type run :: %{
          exchange: Ecto.UUID.t(),
          github_id: pos_integer(),
          login: String.t(),
          repository: String.t() | nil,
          ref: String.t() | nil,
          event_name: String.t() | nil,
          sha: String.t() | nil,
          run_url: String.t() | nil,
          at: DateTime.t()
        }

  @typedoc "A claim waiting for a people manager: its account and person, its run, whether another person claims the same account, and whether the one asking may confirm it."
  @type waiting :: %{
          account: GitHubAccount.t(),
          run: run() | nil,
          contested: boolean(),
          confirmable: boolean()
        }

  @typedoc "Why a call was refused."
  @type refusal :: :forbidden | :not_found | :not_claimable | :already_linked | :changed | :self

  @doc """
  The runs `scope`'s person may claim a GitHub account from: exchanges refused as
  `actor_unknown` in the last #{@claimable_days} days, in applications where they hold
  `ehos.application.deploy` anywhere, one per GitHub account, the newest first, at most
  #{@claimable} accounts, leaving out bots, accounts linked to someone, and accounts this person
  already claimed.
  """
  @spec claimable(Scope.t() | nil) :: [run()]
  def claimable(%Scope{person: %Person{} = person}) do
    newest_per_account =
      from e in unlinked_runs(person),
        distinct: fragment("(?->>'actor_id')", e.details),
        order_by: [desc: e.occurred_at]

    Repo.all(
      from e in subquery(newest_per_account),
        order_by: [desc: e.occurred_at],
        limit: @claimable
    )
    |> Enum.map(&run/1)
    |> Enum.reject(&is_nil/1)
  end

  def claimable(_scope), do: []

  @doc "The GitHub accounts `scope`'s person has claimed or linked, not removed."
  @spec mine(Scope.t() | nil) :: [GitHubAccount.t()]
  def mine(%Scope{person: %Person{id: id}}) do
    Repo.all(
      from g in GitHubAccount,
        where: g.person_id == ^id and is_nil(g.removed_at),
        order_by: [desc: g.claimed_at]
    )
  end

  def mine(_scope), do: []

  @doc """
  Claims the GitHub account the refused run `exchange` names, for `scope`'s person: it must be a
  run `claimable/1` would offer them. The claim keeps the run.
  """
  @spec claim(Scope.t() | nil, term()) :: {:ok, GitHubAccount.t()} | {:error, refusal()}
  def claim(scope, exchange) do
    given = %{"exchange" => Audit.given(exchange)}

    scope
    |> Audit.decide("github_account.claim", [details: given], fn -> claimed(scope, exchange) end)
    |> forbidden()
  end

  @doc """
  The claims waiting for a people manager, the oldest first, each with its person, the run it was
  claimed from, whether another person claims the same account, and whether `scope` may confirm
  it: not their own, unless they are the only people manager (D-152); for someone holding
  `ehos.people.manage`, and refused for anyone else.
  """
  @spec waiting(Scope.t() | nil) :: {:ok, [waiting()]} | {:error, :forbidden}
  def waiting(scope) do
    if manager?(scope) do
      accounts =
        Repo.all(
          from g in GitHubAccount,
            where: is_nil(g.confirmed_at) and is_nil(g.removed_at),
            order_by: [asc: g.claimed_at],
            preload: :person
        )

      runs =
        accounts
        |> Enum.map(& &1.exchange_id)
        |> Enum.reject(&is_nil/1)
        |> then(&Repo.all(from e in Event, where: e.id in ^&1))
        |> Map.new(&{&1.id, run(&1)})

      claims = Enum.frequencies_by(accounts, & &1.github_id)
      alone? = only_manager?(scope)

      {:ok,
       Enum.map(accounts, fn account ->
         %{
           account: account,
           run: runs[account.exchange_id],
           contested: claims[account.github_id] > 1,
           confirmable: account.person_id != scope.person.id or alone?
         }
       end)}
    else
      {:error, :forbidden}
    end
  end

  @doc """
  How many claims wait that `scope`, a people manager, may confirm: those of other people
  (#1094), and their own when nobody else may confirm it (D-152). Refused for anyone else.
  """
  @spec confirmable(Scope.t() | nil) :: {:ok, non_neg_integer()} | {:error, :forbidden}
  def confirmable(scope) do
    if manager?(scope) do
      waiting = from g in GitHubAccount, where: is_nil(g.confirmed_at) and is_nil(g.removed_at)

      waiting =
        if only_manager?(scope),
          do: waiting,
          else: from(g in waiting, where: g.person_id != ^scope.person.id)

      {:ok, Repo.aggregate(waiting, :count)}
    else
      {:error, :forbidden}
    end
  end

  @doc """
  Confirms the claim `id` for the GitHub id `github_id` it names, as a people manager who is not
  its person, or who is and is the only people manager (D-152). Refused when the claim changed,
  was withdrawn or confirmed meanwhile, and when another person has the account linked.
  """
  @spec confirm(Scope.t() | nil, term(), term()) ::
          {:ok, GitHubAccount.t()} | {:error, refusal()}
  def confirm(scope, id, github_id) do
    given = %{"account" => Audit.given(id), "github_id" => Audit.given(github_id)}
    entry = [capability: @manage, details: given]

    scope
    |> Audit.decide("github_account.confirm", entry, fn -> confirmed(scope, id, github_id) end)
    |> forbidden()
  end

  @doc """
  Removes the GitHub account `id`: by its person, or by a people manager. Its runs are no longer
  attributed to anyone, and the next of them is refused.
  """
  @spec remove(Scope.t() | nil, term()) :: {:ok, GitHubAccount.t()} | {:error, refusal()}
  def remove(scope, id) do
    given = %{"account" => Audit.given(id)}

    scope
    |> Audit.decide("github_account.remove", [details: given], fn -> removed(scope, id) end)
    |> forbidden()
  end

  ## Claiming

  # The refused runs of unlinked accounts in the applications `person` may deploy, of the last
  # week, leaving out bots, accounts linked to anyone and accounts `person` already claimed.
  defp unlinked_runs(person) do
    since = DateTime.add(DateTime.utc_now(), -@claimable_days, :day)

    from(e in Event,
      as: :run,
      where:
        e.action == "deployment_identity.exchange" and e.outcome == :refused and
          e.reason == "actor_unknown" and e.occurred_at > ^since,
      where: not like(fragment("?->>'actor'", e.details), "%[bot]"),
      where: not exists(taken(person.id))
    )
    |> in_applications(deployable(person))
  end

  # An account linked to anyone, or claimed by `person_id`, for the run being looked at.
  defp taken(person_id) do
    from g in GitHubAccount,
      where: g.github_id == fragment("(?->>'actor_id')::bigint", parent_as(:run).details),
      where: is_nil(g.removed_at),
      where: not is_nil(g.confirmed_at) or g.person_id == ^person_id
  end

  defp in_applications(query, :all), do: query

  defp in_applications(query, application_ids),
    do: from(e in query, where: e.application_id in ^application_ids)

  defp claimed(scope, exchange) do
    with %Person{} = person <- person(scope) || {:error, :missing_person},
         {:ok, exchange} <- Ecto.UUID.cast(exchange) |> ok_or(:not_claimable),
         %Event{} = event <-
           Repo.one(from e in unlinked_runs(person), where: e.id == ^exchange) ||
             {:error, :not_claimable},
         %{} = run <- run(event) || {:error, :not_claimable} do
      inserted_claim(person, event, run)
    end
  end

  defp inserted_claim(person, event, run) do
    %GitHubAccount{
      person_id: person.id,
      github_id: run.github_id,
      login: run.login,
      claimed_at: DateTime.utc_now(:second),
      exchange_id: event.id
    }
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.unique_constraint(:github_id, name: :github_accounts_claimed_index)
    |> Repo.insert()
    |> case do
      {:ok, account} ->
        {:ok, account,
         subject_id: person.id, details: %{"github_id" => run.github_id, "login" => run.login}}

      # The same person claimed the same account a moment before.
      {:error, _changeset} ->
        {:error, :not_claimable}
    end
  end

  ## Confirming

  defp confirmed(scope, id, github_id) do
    :ok = Authority.lock_bindings(:shared)

    with :ok <- if(manager?(scope), do: :ok, else: {:error, :missing_capability}),
         %GitHubAccount{} = account <- locked(id) || {:error, :not_found},
         :ok <- same_claim(account, github_id),
         {:ok, self?} <- own(account, scope),
         :ok <- if(bot?(account.login), do: {:error, :changed}, else: :ok),
         :ok <- free(account) do
      updated_confirmation(account, scope, self?)
    end
  end

  defp updated_confirmation(account, scope, self?) do
    account
    |> Ecto.Changeset.change(
      confirmed_at: DateTime.utc_now(:second),
      confirmed_by_id: scope.person.id
    )
    |> Ecto.Changeset.unique_constraint(:github_id, name: :github_accounts_linked_index)
    |> Repo.update()
    |> case do
      {:ok, account} ->
        {:ok, account,
         subject_id: account.person_id,
         details: %{
           "github_id" => account.github_id,
           "login" => account.login,
           "self_confirmed" => self?
         }}

      # Another confirmation of the same account committed first.
      {:error, _changeset} ->
        {:error, :already_linked}
    end
  end

  # D-152: one's own claim only when nobody else may confirm it, read under the bindings' lock
  # this confirmation holds, so a people manager bound meanwhile is seen or waited for.
  defp own(%GitHubAccount{person_id: id}, %Scope{person: %Person{id: id}} = scope) do
    if only_manager?(scope), do: {:ok, true}, else: {:error, :self}
  end

  defp own(_account, _scope), do: {:ok, false}

  # The GitHub id the confirmer was shown, as a number or its digits; anything else is not it.
  defp same_claim(%GitHubAccount{} = account, github_id) do
    cond do
      not is_nil(account.confirmed_at) or not is_nil(account.removed_at) -> {:error, :changed}
      github_id(github_id) != account.github_id -> {:error, :changed}
      true -> :ok
    end
  end

  defp github_id(id) when is_integer(id) and id > 0 and id <= @max_id, do: id

  defp github_id(id) when is_binary(id) and byte_size(id) in 1..19 do
    case Integer.parse(id) do
      {id, ""} -> github_id(id)
      _other -> nil
    end
  end

  defp github_id(_id), do: nil

  # Another person's confirmed link holds the account; the unique index is the last word.
  defp free(%GitHubAccount{github_id: github_id, person_id: person_id}) do
    linked =
      Repo.exists?(
        from g in GitHubAccount,
          where:
            g.github_id == ^github_id and not is_nil(g.confirmed_at) and is_nil(g.removed_at) and
              g.person_id != ^person_id
      )

    if linked, do: {:error, :already_linked}, else: :ok
  end

  ## Removing

  # Under D-47's lock, shared, as a confirmation is, so a people manager's capability holds while
  # their removal of someone else's account commits.
  defp removed(scope, id) do
    :ok = Authority.lock_bindings(:shared)

    with %Person{} = person <- person(scope) || {:error, :missing_person},
         %GitHubAccount{} = account <- locked(id) || {:error, :not_found},
         true <- is_nil(account.removed_at) || {:error, :not_found},
         {:ok, as} <- remover(account, person, scope) do
      account =
        account
        |> Ecto.Changeset.change(removed_at: DateTime.utc_now(:second))
        |> Repo.update!()

      {:ok, account,
       as ++
         [
           subject_id: account.person_id,
           details: %{"github_id" => account.github_id, "login" => account.login}
         ]}
    end
  end

  # One's own, or, recorded with the capability that allowed it, anyone's as a people manager.
  defp remover(%GitHubAccount{person_id: id}, %Person{id: id}, _scope), do: {:ok, []}

  defp remover(_account, _person, scope) do
    if manager?(scope),
      do: {:ok, [capability: @manage]},
      else: {:error, :missing_capability, capability: @manage}
  end

  ## Shared

  defp locked(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.one(from g in GitHubAccount, where: g.id == ^id, lock: "FOR UPDATE")
      :error -> nil
    end
  end

  # The applications where `person` may deploy anywhere, or all of them on the whole platform. A
  # refused run names only its application, since the environment is decided later, so a deployer
  # of one environment of it sees the application's.
  defp deployable(person) do
    scopes = Authority.scopes(person, @deploy)

    if :platform in scopes,
      do: :all,
      else: scopes |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
  end

  defp run(%Event{id: id, occurred_at: at, details: details}) do
    with github_id when is_integer(github_id) and github_id > 0 <- details["actor_id"],
         login when is_binary(login) <- details["actor"],
         false <- bot?(login) do
      %{
        exchange: id,
        github_id: github_id,
        login: login,
        repository: details["repository"],
        ref: details["ref"],
        event_name: details["event_name"],
        sha: details["sha"],
        run_url: run_url(details["repository"], details["run_id"]),
        at: at
      }
    else
      _incomplete_or_a_bot -> nil
    end
  end

  # GitHub's page of the run, from what GitHub signed: its repository and run id.
  defp run_url(repository, run_id) when is_binary(repository) and is_integer(run_id),
    do: "https://github.com/#{repository}/actions/runs/#{run_id}"

  defp run_url(_repository, _run_id), do: nil

  # GitHub ends an app's login in `[bot]`, which a person's login cannot hold.
  defp bot?(login), do: String.ends_with?(login, "[bot]")

  defp manager?(scope), do: Authority.allowed?(person(scope), @manage, :platform)

  # No other person, not disabled, holds `ehos.people.manage`, so nobody else could confirm.
  defp only_manager?(%Scope{person: %Person{id: id}}) do
    @manage
    |> Accounts.people_holding(:platform)
    |> Enum.all?(fn {person, _scopes} -> person.id == id end)
  end

  defp person(%Scope{person: %Person{} = person}), do: person
  defp person(_scope), do: nil

  defp ok_or({:ok, value}, _reason), do: {:ok, value}
  defp ok_or(:error, reason), do: {:error, reason}

  # The record keeps why; the caller is told only that they may not.
  defp forbidden({:error, reason}) when reason in [:missing_capability, :missing_person],
    do: {:error, :forbidden}

  defp forbidden(result), do: result
end
