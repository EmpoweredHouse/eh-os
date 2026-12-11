defmodule Ehos.DeploymentIdentities.GitHubAccounts do
  @moduledoc """
  GitHub accounts linked to people (D-110, "Who a deployment is attributed to"): the runs an
  account starts are attributed to its person, and four eyes keeps them from approving what those
  runs put on trial.

  A person links their account by signing in with GitHub through the installation's GitHub App,
  and no one confirms it (D-222). Until that is built, no account can be linked: D-110's claim and
  confirmation are refused, and no claim waits, since the migration to D-222 withdrew them. The
  links D-110 made hold, as proved by a claim (`run_claim`).

  The person, or a people manager, removes a link (`remove/2`); the account's next run is refused.
  It is recorded as `github_account.remove`, with both principals.

  It keeps the attempts to link (`Ehos.DeploymentIdentities.GitHubLinkAttempt`) and prunes those
  past their time (`prune_link_attempts/0`).
  """

  import Ecto.Query

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.DeploymentIdentities.{GitHubAccount, GitHubLinkAttempt}
  alias Ehos.Repo
  alias Ehos.Repo.Prune

  @manage "ehos.people.manage"
  # How long an attempt is kept past its expiry, so `ehosctl`'s last read and the console's still
  # find its outcome.
  @attempt_kept_seconds 3_600

  @typedoc "A refused run, as D-110 offered it to claim an account from; none is offered now."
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

  @typedoc "A claim waiting for a people manager, as D-110 had them; none waits now."
  @type waiting :: %{
          account: GitHubAccount.t(),
          run: run() | nil,
          contested: boolean(),
          confirmable: boolean()
        }

  @typedoc "Why a call was refused."
  @type refusal :: :forbidden | :not_found

  @doc "The runs a person may claim a GitHub account from: none, since D-222 ended claims."
  @spec claimable(Scope.t() | nil) :: [run()]
  def claimable(_scope), do: []

  @doc "The GitHub accounts `scope`'s person has linked, not removed, the newest first."
  @spec mine(Scope.t() | nil) :: [GitHubAccount.t()]
  def mine(%Scope{person: %Person{id: id}}) do
    Repo.all(
      from g in GitHubAccount,
        where: g.person_id == ^id and is_nil(g.removed_at),
        order_by: [desc: g.linked_at]
    )
  end

  def mine(_scope), do: []

  @doc "Refused: D-222 ended D-110's claims, and a person links an account by signing in with GitHub."
  @spec claim(Scope.t() | nil, term()) :: {:error, :forbidden}
  def claim(_scope, _exchange), do: {:error, :forbidden}

  @doc """
  The claims waiting for a people manager: none, since D-222 withdrew them; refused for anyone
  who does not hold `ehos.people.manage`.
  """
  @spec waiting(Scope.t() | nil) :: {:ok, [waiting()]} | {:error, :forbidden}
  def waiting(scope), do: if(manager?(scope), do: {:ok, []}, else: {:error, :forbidden})

  @doc """
  How many claims wait that `scope`, a people manager, may confirm: none, since D-222 withdrew
  them. Refused for anyone else.
  """
  @spec confirmable(Scope.t() | nil) :: {:ok, non_neg_integer()} | {:error, :forbidden}
  def confirmable(scope), do: if(manager?(scope), do: {:ok, 0}, else: {:error, :forbidden})

  @doc "Refused: under D-222 no one confirms a link."
  @spec confirm(Scope.t() | nil, term(), term()) :: {:error, :forbidden}
  def confirm(_scope, _id, _github_id), do: {:error, :forbidden}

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

  @doc """
  Deletes the attempts to link an account that expired more than an hour ago, except one whose
  grant may still be on GitHub (`revoke_failed`) and whose person has not seen the advice to
  revoke it. Called by `Ehos.SignIn.Pruner`, outside any transaction.
  """
  @spec prune_link_attempts() :: :ok
  def prune_link_attempts do
    cutoff = DateTime.add(DateTime.utc_now(:second), -@attempt_kept_seconds)
    prunable = dynamic([a], not a.revoke_failed or not is_nil(a.notice_seen_at))
    _deleted = Prune.delete_before(GitHubLinkAttempt, :expires_at, cutoff, where: prunable)
    :ok
  end

  ## Removing

  # Under D-47's lock, shared, so a people manager's capability holds while their removal of
  # someone else's account commits.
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

  defp manager?(scope), do: Authority.allowed?(person(scope), @manage, :platform)

  defp person(%Scope{person: %Person{} = person}), do: person
  defp person(_scope), do: nil

  # The record keeps why; the caller is told only that they may not.
  defp forbidden({:error, reason}) when reason in [:missing_capability, :missing_person],
    do: {:error, :forbidden}

  defp forbidden(result), do: result
end
