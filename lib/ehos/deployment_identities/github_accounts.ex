defmodule Ehos.DeploymentIdentities.GitHubAccounts do
  @moduledoc """
  GitHub accounts linked to people (D-110, "Who a deployment is attributed to"): the runs an
  account starts are attributed to its person, and four eyes keeps them from approving what those
  runs put on trial.

  Linking takes two people, and nobody types an id or a login:

  1. **The person claims it** from one of their own refused exchanges: `claimable/1` lists recent
     exchanges refused as `actor_unknown` in the applications the person may deploy, each with the
     GitHub id and login GitHub signed, and the person picks theirs (`claim/2`).
  2. **A people manager confirms it**, someone holding `ehos.people.manage` who is not that
     person (`confirm/3`). The confirmation names the exact claim and GitHub id, and is refused if
     the claim was withdrawn or another person has the account linked.
  3. **Either may remove it** (`remove/2`), and the next call of a credential it was issued for is
     refused.

  Only a confirmed link holds the account's id, so a claim cannot block a colleague's. Each step is
  recorded as `github_account.claim`, `.confirm` or `.remove`, with both principals.
  """

  import Ecto.Query

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Audit
  alias Ehos.Audit.Event
  alias Ehos.Authority
  alias Ehos.DeploymentIdentities.GitHubAccount
  alias Ehos.Repo

  @manage "ehos.people.manage"
  @deploy "ehos.application.deploy"
  # How far back a refused run may be claimed from, and how many are offered.
  @claimable_days 7
  @claimable 20

  @typedoc "A refused run a person may claim their account from."
  @type claimable :: %{
          exchange: Ecto.UUID.t(),
          github_id: pos_integer(),
          login: String.t(),
          repository: String.t() | nil,
          ref: String.t() | nil,
          at: DateTime.t()
        }

  @typedoc "Why a call was refused."
  @type refusal :: :forbidden | :not_found | :not_claimable | :already_linked | :changed | :self

  @doc """
  The runs `scope`'s person may claim a GitHub account from: exchanges refused as
  `actor_unknown` in the last #{@claimable_days} days, in applications where they hold
  `ehos.application.deploy`, one per GitHub account, the newest first, at most #{@claimable},
  leaving out accounts already linked to someone or already claimed by this person.
  """
  @spec claimable(Scope.t() | nil) :: [claimable()]
  def claimable(%Scope{person: %Person{} = person}) do
    applications = deployable(person)
    since = DateTime.add(DateTime.utc_now(), -@claimable_days, :day)

    taken =
      from g in GitHubAccount,
        where: is_nil(g.removed_at) and (not is_nil(g.confirmed_at) or g.person_id == ^person.id),
        select: g.github_id

    taken = MapSet.new(Repo.all(taken))

    from(e in Event,
      where:
        e.action == "deployment_identity.exchange" and e.outcome == :refused and
          e.reason == "actor_unknown" and e.application_id in ^applications and
          e.occurred_at > ^since,
      order_by: [desc: e.occurred_at],
      limit: 200
    )
    |> Repo.all()
    |> Enum.map(&claimable_row/1)
    |> Enum.reject(&(is_nil(&1) or MapSet.member?(taken, &1.github_id)))
    |> Enum.uniq_by(& &1.github_id)
    |> Enum.take(@claimable)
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
  Claims the GitHub account a refused run of `exchange` names, for `scope`'s person: it must be
  one `claimable/1` lists for them.
  """
  @spec claim(Scope.t() | nil, term()) :: {:ok, GitHubAccount.t()} | {:error, refusal()}
  def claim(scope, exchange) do
    given = %{"exchange" => Audit.given(exchange)}

    Audit.decide(scope, "github_account.claim", [details: given], fn ->
      with %Person{} = person <- person(scope) || {:error, :forbidden},
           %{} = run <-
             Enum.find(claimable(scope), &(&1.exchange == exchange)) ||
               {:error, :not_claimable} do
        account =
          Repo.insert!(%GitHubAccount{
            person_id: person.id,
            github_id: run.github_id,
            login: run.login,
            claimed_at: DateTime.utc_now(:second)
          })

        {:ok, account,
         subject_id: person.id, details: %{"github_id" => run.github_id, "login" => run.login}}
      end
    end)
  end

  @doc """
  The claims waiting for a people manager, the oldest first, each with its person preloaded; for
  someone holding `ehos.people.manage`, and nothing for anyone else.
  """
  @spec waiting(Scope.t() | nil) :: {:ok, [GitHubAccount.t()]} | {:error, :forbidden}
  def waiting(scope) do
    if manager?(scope) do
      {:ok,
       Repo.all(
         from g in GitHubAccount,
           where: is_nil(g.confirmed_at) and is_nil(g.removed_at),
           order_by: [asc: g.claimed_at],
           preload: :person
       )}
    else
      {:error, :forbidden}
    end
  end

  @doc """
  Confirms the claim `id` for the GitHub id `github_id` it names, as a people manager who is not
  its person. Refused when the claim changed, was withdrawn or confirmed meanwhile, and when
  another person has the account linked.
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
  attributed to anyone, and a credential issued for them is refused at its next call.
  """
  @spec remove(Scope.t() | nil, term()) :: {:ok, GitHubAccount.t()} | {:error, refusal()}
  def remove(scope, id) do
    given = %{"account" => Audit.given(id)}

    scope
    |> Audit.decide("github_account.remove", [details: given], fn -> removed(scope, id) end)
    |> forbidden()
  end

  defp confirmed(scope, id, github_id) do
    :ok = Authority.lock_bindings(:shared)

    with :ok <- if(manager?(scope), do: :ok, else: {:error, :missing_capability}),
         %GitHubAccount{} = account <- locked(id) || {:error, :not_found},
         :ok <- same_claim(account, github_id),
         :ok <- if(account.person_id == scope.person.id, do: {:error, :self}, else: :ok),
         :ok <- free(account) do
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
           details: %{"github_id" => account.github_id, "login" => account.login}}

        # Another confirmation of the same account committed first.
        {:error, _changeset} ->
          {:error, :already_linked}
      end
    end
  end

  defp same_claim(%GitHubAccount{} = account, github_id) do
    cond do
      not is_nil(account.confirmed_at) or not is_nil(account.removed_at) -> {:error, :changed}
      to_string(account.github_id) != to_string(github_id) -> {:error, :changed}
      true -> :ok
    end
  end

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

  defp removed(scope, id) do
    with %Person{} = person <- person(scope) || {:error, :forbidden},
         %GitHubAccount{} = account <- locked(id) || {:error, :not_found},
         true <- is_nil(account.removed_at) || {:error, :not_found},
         :ok <- remover(account, person, scope) do
      account =
        account
        |> Ecto.Changeset.change(removed_at: DateTime.utc_now(:second))
        |> Repo.update!()

      {:ok, account,
       subject_id: account.person_id,
       details: %{"github_id" => account.github_id, "login" => account.login}}
    end
  end

  defp remover(%GitHubAccount{person_id: id}, %Person{id: id}, _scope), do: :ok

  defp remover(_account, _person, scope),
    do: if(manager?(scope), do: :ok, else: {:error, :missing_capability})

  defp locked(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.one(from g in GitHubAccount, where: g.id == ^id, lock: "FOR UPDATE")
      :error -> nil
    end
  end

  # The applications where `person` may deploy, anywhere within them or on the whole platform.
  defp deployable(person) do
    scopes = Authority.scopes(person, @deploy)

    if :platform in scopes do
      Repo.all(from a in Ehos.Applications.Application, select: a.id)
    else
      scopes |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
    end
  end

  defp claimable_row(%Event{id: id, occurred_at: at, details: details}) do
    with github_id when is_integer(github_id) and github_id > 0 <- details["actor_id"],
         login when is_binary(login) <- details["actor"] do
      %{
        exchange: id,
        github_id: github_id,
        login: login,
        repository: details["repository"],
        ref: details["ref"],
        at: at
      }
    else
      _incomplete -> nil
    end
  end

  defp manager?(scope), do: Authority.allowed?(person(scope), @manage, :platform)

  defp person(%Scope{person: %Person{} = person}), do: person
  defp person(_scope), do: nil

  # The record keeps why; the caller is told only that they may not.
  defp forbidden({:error, :missing_capability}), do: {:error, :forbidden}
  defp forbidden(result), do: result
end
