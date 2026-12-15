defmodule Ehos.DeploymentIdentities.GitHubLink do
  @moduledoc false

  # D-222, "Linking an account": a person links their GitHub account by signing in with GitHub
  # through the installation's GitHub App, and no one confirms it.
  # `Ehos.DeploymentIdentities.GitHubAccounts` gives these functions to the console and EHOS's
  # API; its docs say what each does.

  import Ecto.Query

  require Logger

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, PersonNotifier, Scope}
  alias Ehos.Audit
  alias Ehos.Authority

  alias Ehos.DeploymentIdentities.{
    GitHub,
    GitHubAccount,
    GitHubAccounts,
    GitHubApp,
    GitHubLinkAttempt
  }

  alias Ehos.EgressProxy
  alias Ehos.Repo

  @action "github_account.link"
  # D-131: what opens the console, which every role of EHOS gives, at any scope.
  @open "ehos.console.use"
  @authorize_url "https://github.com/login/oauth/authorize"
  # The GitHub App's one callback URL, which its manifest names (D-222, "The GitHub App").
  @callback_path "/github-accounts/callback"
  @accounts_path "/account/profile/github"
  @attempt_seconds 600
  # How long a person's repeated refused takes of one attempt go unrecorded after their first: the
  # attempt's time and the hour `GitHubAccounts` keeps it past its expiry. A row kept longer, for
  # its unseen notice, gets one more recorded refusal a person each 70 minutes.
  @repeat_unrecorded_ms (@attempt_seconds + 3_600) * 1_000
  # As the console's settings ask: a sign-in within the last ten minutes.
  @recent_sign_in_minutes -10
  # The newest attempts with a notice not yet seen that a person keeps; older ones are marked seen,
  # and the pruner removes them.
  @notices_kept 5
  # A person's starts a minute: a few tries, and no loop that fills the table.
  @starts_a_minute 10
  @starts_window_ms 60_000

  @type started :: GitHubAccounts.started()
  @type outcome :: GitHubAccounts.outcome()
  @type callback :: GitHubAccounts.callback()
  @type linked :: %{account: GitHubAccount.t(), grant_left: boolean()}

  ## Starting

  @spec start(Scope.t() | nil, keyword()) ::
          {:ok, started()}
          | {:error,
             :forbidden
             | :not_permitted
             | :no_github_app
             | :sign_in_again
             | :too_many_attempts}
  def start(scope, opts) do
    # Read alone: an error that named the options would print the session's token.
    session = Keyword.get(opts, :session)

    with {:ok, person} <- may_link(scope),
         :ok <- recently_signed_in(scope, session),
         {:ok, app} <- app(scope, person),
         :ok <- not_too_often(scope, person),
         {:ok, attempt} <- started(scope, person, session) do
      {:ok, shown_start(attempt, app)}
    end
  end

  # Each start writes a row that is kept past its expiry, so a person looping on starts is
  # refused before the row, and recorded up to D-169's bound.
  defp not_too_often(scope, person) do
    case Ehos.RateLimit.current().hit(
           "github_link_start:#{person.id}",
           @starts_window_ms,
           @starts_a_minute,
           1
         ) do
      {:allow, _count} -> :ok
      {:deny, _retry_after_ms} -> refused(scope, :too_many_attempts, %{}, person.id)
    end
  end

  defp started(scope, person, session) do
    case Repo.transact(fn -> person.id |> Accounts.locked_person!() |> new_attempt(session) end) do
      {:ok, attempt} -> {:ok, attempt}
      {:error, :not_permitted} -> refused(scope, :not_permitted, %{}, person.id)
    end
  end

  # A person's starts one at a time, so a second waits for the first and then ends it, and never
  # meets the unique index on live attempts. Under the lock again, a person disabled since
  # `may_link/1` read them is refused; a lost capability is not asked again here, as no link
  # comes of it (`still_may_link/1`). The state of an attempt `ehosctl` starts is known to
  # nobody: the console session that takes it gives it a new one (`take/3`).
  defp new_attempt(%Person{disabled_at: nil} = person, session) do
    now = DateTime.utc_now(:second)
    :ok = end_live(person.id, now)
    :ok = keep_newest_notices(person.id, now)
    {state, verifier} = {random(), random()}

    attempt =
      Repo.insert!(%GitHubLinkAttempt{
        person_id: person.id,
        state_hash: hash(state),
        session_token_hash: session && hash(session),
        verifier_hash: session && hash(verifier),
        started_by: if(session, do: :console, else: :ehosctl),
        expires_at: DateTime.add(now, @attempt_seconds)
      })

    {:ok, if(session, do: {attempt, state, verifier}, else: attempt)}
  end

  defp new_attempt(%Person{}, _session), do: {:error, :not_permitted}

  # D-222, step 2: a new start replaces the person's live attempt, an expired one included, which
  # would hold the unique index until the pruner ran. One whose code was sent to GitHub is left to
  # its exchange, which alone knows its outcome, and the index leaves it out; one whose node
  # stopped before GitHub answered is shown as `github_unavailable` once its time is over.
  defp end_live(person_id, now) do
    {_ended, _} =
      Repo.update_all(
        from(a in GitHubLinkAttempt,
          where:
            a.person_id == ^person_id and is_nil(a.outcome) and is_nil(a.exchange_started_at),
          update: [set: [outcome: :not_yours, updated_at: ^now]]
        ),
        []
      )

    :ok
  end

  defp keep_newest_notices(person_id, now) do
    older =
      from a in unseen_notices(person_id, now),
        order_by: [desc: a.inserted_at, desc: a.id],
        offset: ^(@notices_kept - 1),
        select: a.id

    {_marked, _} =
      Repo.update_all(from(a in GitHubLinkAttempt, where: a.id in subquery(older)),
        set: [notice_seen_at: now, updated_at: now]
      )

    :ok
  end

  ## Taking an attempt `ehosctl` started

  @spec take(Scope.t() | nil, term(), String.t()) ::
          {:ok, started()}
          | {:error, :forbidden | :not_permitted | :no_github_app | :not_yours | :sign_in_again}
  def take(scope, id, session) when is_binary(session) do
    with {:ok, person} <- may_link(scope) do
      scope
      |> taken(person, id, session)
      |> refused_or_taken(scope)
    end
  end

  defp taken(scope, person, id, session) do
    {:ok, result} =
      Repo.transact(fn -> {:ok, checked_take(scope, person, locked_attempt(id), session)} end)

    result
  end

  defp checked_take(scope, person, attempt, session) do
    now = DateTime.utc_now(:second)

    with :ok <- takeable(attempt, person, session, now),
         :ok <- recently_signed_in(scope, session),
         {:ok, app} <- github_app() do
      {state, verifier} = {random(), random()}

      attempt =
        attempt
        |> Ecto.Changeset.change(
          state_hash: hash(state),
          session_token_hash: hash(session),
          verifier_hash: hash(verifier)
        )
        |> Repo.update!()

      {:ok, {attempt, state, verifier}, app}
    else
      {:error, :sign_in_again} -> {:error, :sign_in_again}
      {:error, reason} -> {:refused, reason, ended(attempt, reason, false)}
    end
  end

  defp refused_or_taken({:ok, taken, app}, _scope), do: {:ok, shown_start(taken, app)}
  defp refused_or_taken({:error, :sign_in_again}, _scope), do: {:error, :sign_in_again}

  defp refused_or_taken({:refused, reason, attempt}, scope) do
    if first_take_refused?(scope, attempt),
      do: refused(scope, reason, attempt_details(attempt), attempt && attempt.person_id),
      else: {:error, told(reason)}
  end

  # Each person's first refused take of an attempt is recorded, and their next ones within 70
  # minutes are refused unrecorded: the page that names it, loaded again or reconnected, would
  # otherwise record the same refusal each time. Counted on this node, so another node, or this
  # one after a restart, may record one more; an id that names no attempt is recorded each time,
  # up to D-169's bound.
  defp first_take_refused?(%Scope{person: %Person{id: person_id}}, %GitHubLinkAttempt{id: id}) do
    key = "github_link_take_refused:#{person_id}:#{id}"
    match?({:allow, _count}, Ehos.RateLimit.current().hit(key, @repeat_unrecorded_ms, 1, 1))
  end

  defp first_take_refused?(_scope, _attempt), do: true

  # Taken again by the session that took it, as when its page loads again.
  defp takeable(%GitHubLinkAttempt{} = attempt, %Person{id: person_id}, session, now) do
    cond do
      attempt.person_id != person_id -> {:error, :not_yours}
      not fresh?(attempt, now) -> {:error, :not_yours}
      attempt.started_by != :ehosctl -> {:error, :not_yours}
      attempt.session_token_hash not in [nil, hash(session)] -> {:error, :not_yours}
      true -> :ok
    end
  end

  defp takeable(nil, _person, _session, _now), do: {:error, :not_yours}

  defp locked_attempt(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.one(from a in GitHubLinkAttempt, where: a.id == ^id, lock: "FOR UPDATE")
      :error -> nil
    end
  end

  ## The callback

  @spec finish(term(), callback(), term(), term()) ::
          {:ok, linked()} | {:error, GitHubLinkAttempt.refusal() | :not_signed_in, boolean()}
  def finish(state, callback, verifier, session) do
    case session_person(session) do
      %Person{} = person -> finished(person, state, callback, verifier, session)
      nil -> unsigned(state, code?(callback))
    end
  end

  # D-222, step 4: a callback with no console session names nobody, so it records nothing (D-46);
  # it still ends the state it names, so the code is never exchanged. Only the browser that started
  # it knew the state, so a code that came back, in its time or past it, leaves its person the
  # notice to revoke the grant.
  defp unsigned(state, code?) do
    {:ok, _ended} =
      Repo.transact(fn ->
        {:ok, ended(by_state(state), :not_yours, code?)}
      end)

    {:error, :not_signed_in, code?}
  end

  defp finished(person, state, callback, verifier, session) do
    scope = Scope.for_person(person)

    case claimed(person, state, callback, verifier, session) do
      {:ok, attempt, code, app} ->
        exchanged(scope, attempt, code, verifier, app)

      {:refused, reason, attempt} ->
        {:error, _told} =
          refused(scope, reason, attempt_details(attempt), attempt && attempt.person_id)

        _told = told_in_callback(attempt, person, code?(callback), DateTime.utc_now(:second))
        {:error, reason, code?(callback)}
    end
  end

  # D-222, step 4: the state looked up first, each check made, and the attempt marked as sent to
  # GitHub, in one transaction, so two callbacks of one state send GitHub its code once. Any
  # refusal ends the attempt, unless its code was sent: then its exchange says how it ends. A
  # refused code leaves a grant on GitHub, and the attempt says so to its own person, whoever's
  # session brought the code back.
  defp claimed(person, state, callback, verifier, session) do
    {:ok, claimed} =
      Repo.transact(fn ->
        {:ok, checked_callback(person, by_state(state), callback, verifier, session)}
      end)

    claimed
  end

  defp checked_callback(person, attempt, callback, verifier, session) do
    now = DateTime.utc_now(:second)

    with :ok <- callable(attempt, person, verifier, session, now),
         {:ok, code} <- authorized(callback),
         {:ok, app} <- github_app() do
      {:ok, marked(attempt, now), code, app}
    else
      {:error, reason} ->
        {:refused, reason, ended(attempt, reason, code?(callback))}
    end
  end

  # The callback's answer gives the advice to revoke the GitHub App on GitHub, so the notice of an
  # attempt the session's own person started is seen there, marked once the refusal is recorded,
  # as the exchange marks its own last. Another person's attempt keeps its notice for its own
  # person, and a callback of no attempt marks no notice.
  defp told_in_callback(%GitHubLinkAttempt{} = attempt, person, true = _code?, now) do
    if own?(attempt, person), do: seen(attempt, now), else: attempt
  end

  defp told_in_callback(attempt, _person, _code?, _now), do: attempt

  # D-222, step 4: the console session is still the one the person who began it began it in.
  defp callable(%GitHubLinkAttempt{} = attempt, %Person{id: person_id}, verifier, session, now) do
    if fresh?(attempt, now) and attempt.person_id == person_id and
         attempt.session_token_hash == hash(session) and is_binary(verifier) and
         attempt.verifier_hash == hash(verifier),
       do: :ok,
       else: {:error, :not_yours}
  end

  defp callable(nil, _person, _verifier, _session, _now), do: {:error, :not_yours}

  defp own?(%GitHubLinkAttempt{person_id: id}, %Person{id: id}), do: true
  defp own?(_attempt, _person), do: false

  defp authorized({:code, code}) when is_binary(code) and code != "", do: {:ok, code}
  defp authorized({:error, "access_denied"}), do: {:error, :denied}
  # Any other error GitHub's redirect names is the app's, as a callback URL that does not match.
  defp authorized({:error, error}) when is_binary(error), do: {:error, :github_unavailable}
  defp authorized(_neither), do: {:error, :not_yours}

  # D-222, step 5: marked before the code goes to GitHub. The grant may be on GitHub from here on,
  # until GitHub says it revoked it.
  defp marked(attempt, now) do
    attempt
    |> Ecto.Changeset.change(exchange_started_at: now, revoke_failed: true)
    |> Repo.update!()
  end

  # D-222, step 5: GitHub, outside any transaction. Each token stays in this process, and no line
  # logged names it.
  defp exchanged(scope, attempt, code, verifier, app) do
    github = GitHub.current()
    opts = EgressProxy.request_options(EgressProxy.configured())

    case github.exchange_code(code, verifier, redirect_uri(), app, opts) do
      {:ok, token} ->
        user = github.user(token, opts)
        revoked? = revoked?(github.revoke_grant(token, app, opts))
        answered(scope, attempt, user, revoked?)

      {:error, :code_refused} ->
        answered(scope, attempt, {:error, :not_yours}, false)

      {:error, :github_unavailable} ->
        answered(scope, attempt, {:error, :github_unavailable}, false)
    end
  end

  defp revoked?(:ok), do: true

  defp revoked?({:error, :github_unavailable}) do
    Logger.warning(
      "GitHub did not revoke the grant of a person who linked their GitHub account; " <>
        "the person is told to revoke the GitHub App on GitHub"
    )

    false
  end

  defp answered(scope, attempt, {:ok, user}, revoked?) do
    :ok = remove_claims()
    linked(scope, attempt, user, revoked?)
  end

  defp answered(scope, attempt, {:error, reason}, revoked?) do
    attempt = concluded(attempt, reason, revoked?)
    {:error, _told} = refused(scope, reason, attempt_details(attempt), attempt.person_id)
    :ok = advised(attempt, revoked?)
    {:error, reason, not revoked?}
  end

  # D-222, "The links and claims made under D-110": GitHub named a valid user through the app, so
  # the app works, and every link a claim proved goes, in a transaction of its own that stands
  # whatever happens to this link. Each removal is a conditional update, so one answer removes and
  # records a link, and an answer after it nothing.
  defp remove_claims do
    {:ok, :removed} =
      Repo.transact(fn ->
        {_count, removed} =
          Repo.update_all(
            from(g in GitHubAccount,
              where: g.proof == :run_claim and is_nil(g.removed_at),
              select: g
            ),
            set: [removed_at: DateTime.utc_now(:second)]
          )

        Enum.each(removed, &record_removal/1)
        {:ok, :removed}
      end)

    :ok
  end

  defp record_removal(%GitHubAccount{} = account) do
    Audit.allowed!(Scope.governance(), "github_account.remove",
      subject_id: account.person_id,
      details: %{
        "account" => account.id,
        "github_id" => account.github_id,
        "login" => account.login,
        "reason" => "not_proven_by_github"
      }
    )
  end

  # D-222, step 7: one transaction, under D-47's lock taken shared, so a person disabled while
  # GitHub answered is seen, and a disabling waits for a link in flight.
  defp linked(scope, attempt, user, revoked?) do
    details =
      attempt
      |> attempt_details()
      |> Map.merge(%{"github_id" => user.id, "login" => user.login, "proof" => "github_sign_in"})

    decided =
      Audit.decide(
        scope,
        @action,
        [subject_id: attempt.person_id, details: details],
        fn -> link(attempt, user, revoked?) end,
        bounded: true
      )

    case decided do
      {:ok, account} ->
        :ok = mail(attempt.person_id, account)
        :ok = advised(attempt, revoked?)
        {:ok, %{account: account, grant_left: not revoked?}}

      {:error, reason} ->
        _concluded = concluded(attempt, outcome(reason), revoked?)
        :ok = advised(attempt, revoked?)
        {:error, outcome(reason), not revoked?}
    end
  end

  defp link(attempt, user, revoked?) do
    :ok = Authority.lock_bindings(:shared)

    with :ok <- still_may_link(attempt.person_id),
         {:ok, account} <- linked_account(attempt.person_id, user) do
      _concluded = concluded(attempt, :linked, revoked?)
      {:ok, account, []}
    end
  end

  # Asked again under the lock: a person disabled, or whose last role went, while GitHub answered.
  # A lost capability is recorded as one, and told as `:not_permitted`, as a disabling is.
  defp still_may_link(person_id) do
    person = Accounts.get_person!(person_id)

    cond do
      Person.disabled?(person) -> {:error, :not_permitted}
      Authority.console?(person) -> :ok
      true -> {:error, :missing_capability, capability: @open}
    end
  end

  # A person relinking an account linked to them keeps that link, its login brought up to date.
  defp linked_account(person_id, user) do
    holding =
      Repo.one(
        from g in GitHubAccount,
          where: g.github_id == ^user.id and is_nil(g.removed_at),
          lock: "FOR UPDATE"
      )

    case holding do
      %GitHubAccount{person_id: ^person_id} = own ->
        {:ok, own |> Ecto.Changeset.change(login: user.login) |> Repo.update!()}

      %GitHubAccount{} ->
        {:error, :already_linked}

      nil ->
        new_link(person_id, user)
    end
  end

  # Another person's link of the account, committed while this one waited, is the index's.
  defp new_link(person_id, user) do
    %GitHubAccount{
      person_id: person_id,
      github_id: user.id,
      login: user.login,
      linked_at: DateTime.utc_now(:second),
      proof: :github_sign_in
    }
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.unique_constraint(:github_id, name: :github_accounts_linked_index)
    |> Repo.insert()
    |> case do
      {:ok, account} -> {:ok, account}
      {:error, _taken} -> {:error, :already_linked}
    end
  end

  # D-222, step 8: once the link is committed, where the installation sends mail, so a link the
  # person did not make does not go unseen.
  defp mail(person_id, account) do
    _sent =
      if Ehos.Mailer.enabled?() do
        PersonNotifier.deliver_github_account_linked(
          Accounts.get_person!(person_id),
          account.login,
          Ehos.Console.url() <> @accounts_path
        )
      end

    :ok
  end

  ## The outcome

  @spec attempt(Scope.t() | nil, term()) :: {:ok, outcome()} | {:error, :not_found}
  def attempt(%Scope{person: %Person{id: person_id}}, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %GitHubLinkAttempt{person_id: ^person_id} = attempt <- Repo.get(GitHubLinkAttempt, id) do
      now = DateTime.utc_now(:second)
      {:ok, attempt |> seen(now) |> shown(now)}
    else
      _theirs_or_none -> {:error, :not_found}
    end
  end

  def attempt(_scope, _id), do: {:error, :not_found}

  @spec notices(Scope.t() | nil) :: [outcome()]
  def notices(%Scope{person: %Person{id: person_id}}) do
    now = DateTime.utc_now(:second)

    person_id
    |> unseen_notices(now)
    |> order_by([a], desc: a.inserted_at, desc: a.id)
    |> limit(@notices_kept)
    |> Repo.all()
    |> Enum.map(&(&1 |> seen(now) |> shown(now)))
  end

  def notices(_scope), do: []

  # The advice to revoke the app on GitHub, shown once its attempt has ended: by an outcome, or
  # by its time, when the node that sent GitHub the code stopped before it answered.
  defp unseen_notices(person_id, now) do
    from a in GitHubLinkAttempt,
      where:
        a.person_id == ^person_id and a.revoke_failed and is_nil(a.notice_seen_at) and
          (not is_nil(a.outcome) or a.expires_at <= ^now)
  end

  defp seen(%GitHubLinkAttempt{} = attempt, now) do
    if notice?(attempt, now) and is_nil(attempt.notice_seen_at),
      do: attempt |> Ecto.Changeset.change(notice_seen_at: now) |> Repo.update!(),
      else: attempt
  end

  defp notice?(attempt, now),
    do: attempt.revoke_failed and (attempt.outcome != nil or not live?(attempt, now))

  # A link the person already had is never the attempt's outcome: only the attempt's row says it.
  defp shown(%GitHubLinkAttempt{} = attempt, now) do
    %{
      id: attempt.id,
      outcome: shown_outcome(attempt, now),
      revoke_failed: notice?(attempt, now),
      expires_at: attempt.expires_at
    }
  end

  # An attempt past its time without an outcome ended there: its person never came back, or the
  # node that sent its code stopped before GitHub answered. Accepted: an exchange sent in the last
  # seconds that GitHub answers late can still replace `github_unavailable` with its own outcome.
  defp shown_outcome(%GitHubLinkAttempt{outcome: nil} = attempt, now) do
    cond do
      live?(attempt, now) -> :waiting
      attempt.exchange_started_at -> :github_unavailable
      true -> :not_yours
    end
  end

  defp shown_outcome(attempt, _now), do: attempt.outcome

  ## Shared

  defp may_link(%Scope{person: %Person{id: id}} = scope) do
    person = Accounts.get_person!(id)

    cond do
      not is_nil(person.disabled_at) ->
        refused(scope, :not_permitted, %{}, id)

      not Authority.console?(person) ->
        refused(scope, :missing_capability, %{}, id)

      true ->
        {:ok, person}
    end
  end

  defp may_link(scope), do: refused(scope, :missing_capability, %{}, nil)

  # D-222, step 1: before EHOS sends a console session's browser to GitHub. An attempt `ehosctl`
  # starts sends none; its page checks when it takes it.
  defp recently_signed_in(_scope, nil), do: :ok

  defp recently_signed_in(%Scope{person: person}, _session) do
    if Accounts.sudo_mode?(person, @recent_sign_in_minutes),
      do: :ok,
      else: {:error, :sign_in_again}
  end

  defp app(scope, person) do
    case github_app() do
      {:ok, app} -> {:ok, app}
      {:error, :no_github_app} -> refused(scope, :no_github_app, %{}, person.id)
    end
  end

  defp github_app do
    case GitHubApp.current().app() do
      %GitHubApp{} = app -> {:ok, app}
      :none -> {:error, :no_github_app}
    end
  end

  defp session_person(session) when is_binary(session) do
    case Accounts.get_person_by_session_token(session) do
      {%Person{} = person, _inserted_at} -> person
      nil -> nil
    end
  end

  defp session_person(_session), do: nil

  defp by_state(state) when is_binary(state),
    do:
      Repo.one(
        from a in GitHubLinkAttempt, where: a.state_hash == ^hash(state), lock: "FOR UPDATE"
      )

  defp by_state(_state), do: nil

  # Waiting, in its time, and its code not yet sent to GitHub.
  defp fresh?(attempt, now), do: live?(attempt, now) and is_nil(attempt.exchange_started_at)

  defp live?(attempt, now),
    do: is_nil(attempt.outcome) and DateTime.after?(attempt.expires_at, now)

  # Ends an attempt refused before its code went to GitHub, `grant_left?` when the refused code
  # leaves its person's grant there. One ended keeps its outcome, though a code that comes back for
  # it still leaves the grant, as for an attempt a newer start replaced while its person was on
  # GitHub. One whose code was sent is its exchange's to end (`concluded/3`).
  defp ended(
         %GitHubLinkAttempt{outcome: nil, exchange_started_at: nil} = attempt,
         reason,
         grant_left?
       ) do
    attempt
    |> Ecto.Changeset.change(outcome: outcome(reason), revoke_failed: grant_left?)
    |> Repo.update!()
  end

  defp ended(
         %GitHubLinkAttempt{exchange_started_at: nil, revoke_failed: false} = attempt,
         _reason,
         true = _grant_left?
       ) do
    attempt
    |> Ecto.Changeset.change(revoke_failed: true, notice_seen_at: nil)
    |> Repo.update!()
  end

  defp ended(attempt, _reason, _grant_left?), do: attempt

  # The exchange's own end of the attempt it marked, which no other writer changes.
  defp concluded(attempt, outcome, revoked?) do
    attempt
    |> Ecto.Changeset.change(outcome: outcome, revoke_failed: not revoked?)
    |> Repo.update!()
  end

  # The exchange runs in its own person's session, and the callback's answer gives them the advice
  # to revoke the GitHub App on GitHub, so the notice is seen there. Marked as the exchange's last
  # write, once that answer is ready: a write before it that fails leaves the notice on the
  # person's page. An update whose `where` is the condition, as only an unseen notice is marked.
  defp advised(_attempt, true = _revoked?), do: :ok

  defp advised(%GitHubLinkAttempt{id: id}, false) do
    now = DateTime.utc_now(:second)

    {_marked, _rows} =
      Repo.update_all(
        from(a in GitHubLinkAttempt, where: a.id == ^id and is_nil(a.notice_seen_at)),
        set: [notice_seen_at: now, updated_at: now]
      )

    :ok
  end

  defp outcome(:missing_capability), do: :not_permitted
  defp outcome(reason), do: reason

  # D-169: a person looping on a link they may not make is refused all the same, unrecorded past
  # the bound, so they cannot fill the record.
  defp refused(scope, reason, details, subject_id) do
    entry =
      [details: details, subject_id: subject_id] ++
        if(reason == :missing_capability, do: [capability: @open], else: [])

    _recorded =
      Audit.recordable_refusal?(scope, @action, kind(reason)) and
        Audit.refused(scope, @action, reason, entry)

    {:error, told(reason)}
  end

  defp kind(:missing_capability), do: :capability
  defp kind(_reason), do: :decision

  defp told(:missing_capability), do: :forbidden
  defp told(reason), do: reason

  defp attempt_details(%GitHubLinkAttempt{id: id}), do: %{"attempt" => id}
  defp attempt_details(nil), do: %{}

  # D-222, step 5: a code GitHub's redirect carried that EHOS did not exchange leaves the grant of
  # whoever authorized on GitHub.
  defp code?({:code, code}) when is_binary(code), do: true
  defp code?(_callback), do: false

  defp shown_start({%GitHubLinkAttempt{} = attempt, state, verifier}, app) do
    %{
      id: attempt.id,
      expires_at: attempt.expires_at,
      redirect: %{url: authorize_url(app, state, verifier), state: state, verifier: verifier}
    }
  end

  defp shown_start(%GitHubLinkAttempt{} = attempt, _app),
    do: %{id: attempt.id, expires_at: attempt.expires_at, redirect: nil}

  defp authorize_url(app, state, verifier) do
    query =
      URI.encode_query(
        client_id: app.client_id,
        redirect_uri: redirect_uri(),
        state: state,
        code_challenge: Base.url_encode64(hash(verifier), padding: false),
        code_challenge_method: "S256"
      )

    @authorize_url <> "?" <> query
  end

  defp redirect_uri, do: Ehos.Console.url() <> @callback_path

  defp random, do: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

  defp hash(value) when is_binary(value), do: :crypto.hash(:sha256, value)
  defp hash(_value), do: nil
end
