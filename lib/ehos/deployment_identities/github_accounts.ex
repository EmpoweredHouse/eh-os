defmodule Ehos.DeploymentIdentities.GitHubAccounts do
  @moduledoc """
  GitHub accounts linked to people (D-110, "Who a deployment is attributed to"): the runs an
  account starts are attributed to its person, and four eyes keeps them from approving what those
  runs put on trial.

  A person links their own account by signing in with GitHub through the installation's GitHub
  App, and no one confirms it (D-222). An attempt starts in the console or from `ehosctl`
  (`start/2`), a console session of its person takes one `ehosctl` started (`take/3`), GitHub's
  redirect finishes it (`finish/4`), and its person reads how it ended (`attempt/2`,
  `notices/1`). Each link is recorded as `github_account.link`, and a person's refused links up to
  60 a minute, as D-169 bounds a person's refusals elsewhere.

  The first answer GitHub gives through the app removes the links D-110 made, proved by a claim
  (`run_claim`): their people link again. The person, or a people manager, removes a link
  (`remove/2`); the account's next run is refused.

  It keeps the attempts to link (`Ehos.DeploymentIdentities.GitHubLinkAttempt`) and prunes those
  past their time (`prune_link_attempts/0`).
  """

  import Ecto.Query

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.DeploymentIdentities.{GitHubAccount, GitHubApp, GitHubLink, GitHubLinkAttempt}
  alias Ehos.Repo
  alias Ehos.Repo.Prune

  @manage "ehos.people.manage"
  # How long an attempt is kept past its expiry, so `ehosctl`'s last read and the console's still
  # find its outcome.
  @attempt_kept_seconds 3_600

  @typedoc "Why a call was refused."
  @type refusal :: :forbidden | :not_found

  @typedoc """
  An attempt started: its id, when its state expires, and, for a console session, where its
  browser goes: GitHub's authorization page, the state it carries and the PKCE verifier, which
  the caller keeps in the browser's session and gives `finish/4`. `nil` for an attempt `ehosctl`
  started, until a console session of its person takes it.
  """
  @type started :: %{
          id: Ecto.UUID.t(),
          expires_at: DateTime.t(),
          redirect: %{url: String.t(), state: String.t(), verifier: String.t()} | nil
        }

  @typedoc """
  How an attempt stands, for its own person: `:waiting`, `:linked` or why it was refused, and
  whether the advice to revoke the GitHub App on GitHub is due (`revoke_failed`).
  """
  @type outcome :: %{
          id: Ecto.UUID.t(),
          outcome: :waiting | :linked | GitHubLinkAttempt.refusal(),
          revoke_failed: boolean(),
          expires_at: DateTime.t()
        }

  @typedoc """
  What GitHub's redirect to the callback carried: `{:code, code}`, or `{:error, error}` with
  GitHub's `error` parameter (`access_denied` when the person declined).
  """
  @type callback :: {:code, String.t()} | {:error, String.t() | nil}

  @doc """
  Starts an attempt to link a GitHub account to `scope`'s person, who must hold
  `ehos.console.use`, which opens the console, and not be disabled. `session:` is the console
  session's token, which the attempt is bound to, or `nil` for an attempt `ehosctl` starts, which
  a console session takes later (`take/3`). It ends the person's attempt whose code was not sent
  to GitHub, an expired one included; one whose code was sent is left to its exchange.

  A console start needs a sign-in within the last ten minutes, or is `:sign_in_again`, unrecorded.
  Refused, and recorded up to D-169's bound: `:forbidden`, `:not_permitted` (disabled),
  `:no_github_app` when the installation has no GitHub App, and `:too_many_attempts` past 10
  starts a minute.
  """
  @spec start(Scope.t() | nil, session: String.t() | nil) ::
          {:ok, started()}
          | {:error,
             :forbidden
             | :not_permitted
             | :no_github_app
             | :sign_in_again
             | :too_many_attempts}
  defdelegate start(scope, opts), to: GitHubLink

  @doc """
  The console session `session` of `scope`'s person takes the attempt `id` that `ehosctl` started,
  as its state, and gets where to send its browser. An attempt of another person, or not live, is
  refused as `:not_yours`, and, if its code was never sent, ended. Each person's first refusal of
  an attempt is recorded, and their next ones within 70 minutes are not, so a page loaded again
  records no second refusal. Needs a sign-in within the last ten minutes, as `start/2` does.
  """
  @spec take(Scope.t() | nil, term(), String.t()) ::
          {:ok, started()}
          | {:error, :forbidden | :not_permitted | :no_github_app | :not_yours | :sign_in_again}
  defdelegate take(scope, id, session), to: GitHubLink

  @doc """
  Finishes the attempt that `state` names, from GitHub's redirect (`callback`), with the PKCE
  `verifier` and the console session token `session` of the browser that came back.

  The state, the session, the verifier, its time and its single use are checked before GitHub is
  sent the code. A refusal is recorded up to D-169's bound, and ends the attempt, unless its code
  was already sent to GitHub: then only its exchange, or its time, ends it. Without a console
  session it ends the state, records nothing and is `:not_signed_in`. Then GitHub is asked
  who signed in, and the grant is revoked; the first valid answer removes every link proved by a
  claim. The link is made under D-47's lock, and its person mailed where mail is set up.

  `grant_left` says whether the person's grant may still be on GitHub, so the page tells them to
  revoke the GitHub App there. The attempt then keeps that notice for its own person, whoever's
  session brought the code back. Its own person's session tells them in the answer, so the
  attempt's notice is marked seen; no other notice of theirs is.
  """
  @spec finish(term(), callback(), term(), term()) ::
          {:ok, %{account: GitHubAccount.t(), grant_left: boolean()}}
          | {:error, GitHubLinkAttempt.refusal() | :not_signed_in, grant_left :: boolean()}
  defdelegate finish(state, callback, verifier, session), to: GitHubLink

  @doc """
  How the attempt `id` stands, to its own person only, `:not_found` to anyone else. A notice of a
  grant left on GitHub is marked seen once this shows it, so call it only where the person sees
  the answer: a LiveView once connected, not in its first, static render.
  """
  @spec attempt(Scope.t() | nil, term()) :: {:ok, outcome()} | {:error, :not_found}
  defdelegate attempt(scope, id), to: GitHubLink

  @doc """
  The ended attempts of `scope`'s person whose grant may still be on GitHub and whose advice they
  have not seen, the newest first, at most 5; each is marked seen, so call it only where the
  person sees the answer: a LiveView once connected, not in its first, static render.
  """
  @spec notices(Scope.t() | nil) :: [outcome()]
  defdelegate notices(scope), to: GitHubLink

  @doc """
  The GitHub accounts `scope`'s person has linked, not removed, the newest first. `limit:` gives a
  page of at most that many, and `before:` the `{linked_at, id}` of the last account of the page
  before, to read the next page.
  """
  @spec mine(Scope.t() | nil, limit: pos_integer(), before: {DateTime.t(), Ecto.UUID.t()} | nil) ::
          [GitHubAccount.t()]
  def mine(scope, opts \\ [])

  def mine(%Scope{person: %Person{id: id}}, opts) do
    from(g in GitHubAccount,
      where: g.person_id == ^id and is_nil(g.removed_at),
      order_by: [desc: g.linked_at, desc: g.id]
    )
    |> before(Keyword.get(opts, :before))
    |> page(Keyword.get(opts, :limit))
    |> Repo.all()
  end

  def mine(_scope, _opts), do: []

  defp before(query, nil), do: query

  defp before(query, {%DateTime{} = linked_at, id}),
    do: where(query, [g], g.linked_at < ^linked_at or (g.linked_at == ^linked_at and g.id < ^id))

  defp page(query, nil), do: query
  defp page(query, limit), do: limit(query, ^limit)

  @doc """
  Whether the installation has a GitHub App, without which no one can link an account and every
  run of a trusted repository is refused (D-222, "An installation without a GitHub App").
  """
  @spec app?() :: boolean()
  def app?, do: GitHubApp.current().app() != :none

  @doc """
  Every GitHub account linked to a person, not removed, the newest first, for a holder of
  `ehos.people.manage`; refused for anyone else. `person:` gives only the accounts of that person,
  as the person's page in the console shows them.
  """
  @spec list(Scope.t() | nil, person: Ecto.UUID.t()) ::
          {:ok, [GitHubAccount.t()]} | {:error, :forbidden}
  def list(scope, opts \\ []) do
    if manager?(scope),
      do:
        {:ok,
         from(g in GitHubAccount, where: is_nil(g.removed_at), order_by: [desc: g.linked_at])
         |> of_person(Keyword.get(opts, :person))
         |> Repo.all()},
      else: {:error, :forbidden}
  end

  defp of_person(query, nil), do: query
  defp of_person(query, person_id), do: where(query, [g], g.person_id == ^person_id)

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
