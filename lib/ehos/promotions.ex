defmodule Ehos.Promotions do
  @moduledoc """
  Promoting a candidate to a production environment, and approving it (D-105).

  A **candidate** is a deployment `active` in an ephemeral environment of its application (D-98).
  A **promotion** takes one candidate to one production environment, and is a record of its own,
  `requested → approved | refused | withdrawn` (`Ehos.Promotions.Promotion`):

  - `request/4`, by a person who holds `ehos.application.deploy` for the application in that
    production environment. Refused when the candidate is not one, the environment is not a
    production one, or production's decision would be refused today, but for the authority it
    needs (`Ehos.Deployments.refusals/3`), or when it would stop publishing a name another
    application there subscribes to (D-132, `Ehos.Landscape.Readers`). With `break:` a reason, it
    breaks those readers on purpose: it is made, keeps the reason and the applications it breaks,
    and waits only for someone who may approve their promotions too. It keeps the candidate's image
    and digests, and the version in force in production. One request waits per application there (#649):
    - the same person asking again for the same candidate, with production as it was, gets the
      request already waiting, and nothing new is made;
    - a request someone else made, still approvable against the version in force, is replaced only
      when `replace:` names it, and is otherwise refused as `{:already_requested, id}`, naming the
      one waiting, so nobody withdraws a request they were not shown;
    - any other waiting request (the person's own, or one the version in force has moved past) is
      withdrawn by the new one.
  - `approve/2`, by a person who holds `ehos.release.approve` there, and `ehos.application.register`
    as well when the manifest's authority is not the one in force (D-52, P-6). With four eyes on,
    neither the candidate's deployer nor the requester may approve (`:self_approval`). The approval
    decides production's deployment, the decision `Ehos.Deployments.deploy/5` makes, for the
    requester, who is its deployer and must still hold `ehos.application.deploy` there, from the
    same image and manifest (FM-26), against production's names, bindings and secrets (FM-23).
    Under that decision's lock, the readers there are checked (D-132, FM-27): a promotion that would
    stop publishing a name another application there subscribes to is refused as
    `:would_be_refused`, unless it was asked for as a break on purpose and the approver holds
    `ehos.release.approve` there for each application it breaks (`:readers_not_held` otherwise).
    When that decision is refused, the approval is, and the promotion stays requested.
  - `refuse/3`, by a holder of `ehos.release.approve` there, with a reason.
  - `withdraw/2`, by its requester or a holder of `ehos.application.deploy` there. A candidate that
    stops being active withdraws its promotion (`withdraw_with_candidates/2`).

  Every decision, refused as well as allowed, is in the audit record (D-39), as `promotion.*`.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Builds,
      Ehos.Deployments,
      Ehos.Environments,
      Ehos.Installation,
      Ehos.Landscape,
      Ehos.Mail,
      Ehos.Mailer,
      Ehos.Repo,
      Ehos.Secrets,
      Ehos.Text
    ],
    exports: [Promotion]

  import Ecto.Query, only: [from: 2, dynamic: 2]

  require Logger

  # #749: how long recording four eyes waits for its lock and its queries, at a server's start.
  @record_timeout :timer.seconds(10)

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Applications.{Application, Manifest, ManifestVersion, VersionInForce}
  alias Ehos.Applications.EhosYaml
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Builds
  alias Ehos.Builds.Build
  alias Ehos.Deployments
  alias Ehos.Deployments.{Deployment, Source}
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Landscape.Readers, as: ReaderCheck
  alias Ehos.Mail.Relay, as: MailRelay
  alias Ehos.Promotions.{Promotion, Readers, Settings, WaitingMail}
  alias Ehos.Repo
  alias Ehos.Secrets

  @deploy "ehos.application.deploy"
  @register "ehos.application.register"
  @approve "ehos.release.approve"

  @type refusal ::
          :forbidden
          | :not_found
          | :not_a_candidate
          | :not_production
          | :would_be_refused
          | {:would_be_refused, [String.t()]}
          | :not_requested
          | :candidate_gone
          | :self_approval
          | :secrets_unavailable
          | :invalid_reason
          | :requester_cannot_deploy
          | :invalid_break_reason
          | :readers_not_held
          | {:already_requested, Ecto.UUID.t() | nil}
          | Deployments.refusal()

  @summaries %{
    forbidden: "the promotion needs a capability the caller does not hold there",
    not_found: "no such application, environment, candidate or promotion",
    not_a_candidate:
      "the deployment is not a candidate: active in an ephemeral environment of its application",
    not_production: "a promotion is to a production environment",
    would_be_refused: "production's deployment would be refused; the details say why",
    not_requested: "the promotion was already decided",
    candidate_gone: "the candidate is no longer active, and the promotion is withdrawn",
    self_approval:
      "with four eyes, neither the candidate's deployer nor the requester may approve it",
    secrets_unavailable: "the secret store did not answer, and the manifest declares secrets",
    invalid_reason: "a refusal's reason is text of 1 to 1024 characters",
    invalid_break_reason:
      "the reason for breaking the readers on purpose is text of 1 to 1024 characters",
    readers_not_held:
      "the promotion breaks its readers on purpose, and only someone who holds " <>
        "ehos.release.approve there for each application it breaks may approve it",
    requester_cannot_deploy:
      "the requester no longer holds ehos.application.deploy there, so the promotion cannot be " <>
        "approved; ask for it again",
    already_requested:
      "someone else's promotion of this application waits there; review it, or replace it, which " <>
        "withdraws theirs"
  }

  @doc "Whether `refusal`, one of `{:would_be_refused, refusals}`, is a reader it breaks (D-132)."
  @spec breaks_readers?(String.t()) :: boolean()
  defdelegate breaks_readers?(refusal), to: Readers, as: :refusal?

  @doc "What a refusal says without its details, for the API and the console."
  @spec summary(term()) :: String.t()
  def summary(reason) when is_map_key(@summaries, reason), do: @summaries[reason]
  def summary({:would_be_refused, _refusals}), do: @summaries[:would_be_refused]
  def summary({:already_requested, _waiting}), do: @summaries[:already_requested]
  def summary(reason), do: Deployments.summary(reason)

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map): `four_eyes:` from `EHOS_PROMOTION_FOUR_EYES`, `"true"` or
  `"false"`, and off when it is unset (D-128). Raises `ArgumentError` on anything else, so a
  mistyped value is never taken for either.

      iex> Ehos.Promotions.from_env!(%{"EHOS_PROMOTION_FOUR_EYES" => "true"})
      [four_eyes: true]
      iex> Ehos.Promotions.from_env!(%{"EHOS_PROMOTION_FOUR_EYES" => "false"})
      [four_eyes: false]
      iex> Ehos.Promotions.from_env!(%{})
      [four_eyes: false]
  """
  @spec from_env!(%{String.t() => String.t()}) :: keyword()
  def from_env!(env) do
    case env["EHOS_PROMOTION_FOUR_EYES"] do
      nil ->
        [four_eyes: false]

      "true" ->
        [four_eyes: true]

      "false" ->
        [four_eyes: false]

      _other ->
        raise ArgumentError, "EHOS_PROMOTION_FOUR_EYES must be true or false"
    end
  end

  @doc """
  Whether four eyes holds: off unless the installation's chart turned it on
  (`governance.promotion.fourEyes`, D-105, D-128). Nothing in the console or the API changes it.
  """
  @spec four_eyes?() :: boolean()
  def four_eyes?, do: Settings.current().four_eyes?()

  @doc """
  Records the installation's four eyes, `four_eyes?/0`, as `installation.four_eyes`, the
  governance plane's own decision (`Scope.governance/0`), when it differs from the last one it
  recorded, or none was (#749). The governance plane's server runs it as it starts
  (`record_at_start/0`), with the setting it enforces, so a change the chart made between two
  starts is in the audit record, with what it was; the first is recorded with `was` none. Two
  servers starting at once record it once. While a rollout runs, servers before and after it
  enforce each their own, and one that restarts then records what it enforces: the record follows
  the servers, not the chart.
  """
  @spec record_setting() :: {:unchanged, boolean()} | {:changed, boolean(), boolean() | nil}
  def record_setting do
    {:ok, recorded} =
      Repo.transact(
        fn ->
          _ =
            Repo.query!(
              "SELECT pg_advisory_xact_lock(hashtext('ehos.installation'), hashtext('four_eyes'))",
              [],
              timeout: @record_timeout
            )

          current = four_eyes?()

          case last_setting() do
            %Audit.Event{details: %{"four_eyes" => ^current}} ->
              {:ok, {:unchanged, current}}

            last ->
              was = last && last.details["four_eyes"]

              _recorded =
                Audit.allowed!(Scope.governance(), "installation.four_eyes",
                  details: %{"four_eyes" => current, "was" => was}
                )

              {:ok, {:changed, current, was}}
          end
        end,
        timeout: @record_timeout
      )

    recorded
  end

  @doc """
  `record_setting/0`, logged, tried `attempts` times `interval` ms apart while the database does
  not answer, as a server that serves runs it as it starts (`Ehos.Application`): it runs beside
  the endpoint, and nobody waits for it. Given up, it says so, and the next start records it.
  """
  @spec record_at_start(pos_integer(), non_neg_integer()) :: :ok | :gave_up
  def record_at_start(attempts \\ 20, interval \\ 3_000) do
    case record_setting() do
      {:unchanged, current} ->
        Logger.info("Four eyes on promotions: #{on_off(current)}")

      {:changed, current, nil} ->
        Logger.info("Four eyes on promotions: #{on_off(current)}, recorded for the first time")

      {:changed, current, was} ->
        Logger.info(
          "Four eyes on promotions: #{on_off(current)}, recorded as changed from #{on_off(was)}"
        )
    end
  rescue
    exception in [DBConnection.ConnectionError, Postgrex.Error] ->
      if attempts > 1 do
        Process.sleep(interval)
        record_at_start(attempts - 1, interval)
      else
        Logger.error(
          "Four eyes on promotions were not recorded: #{Exception.message(exception)}. " <>
            "The next start records them."
        )

        :gave_up
      end
  end

  defp on_off(true), do: "on"
  defp on_off(false), do: "off"

  @doc """
  The installation's four eyes, and since when it has held as it does: the time of the last
  `installation.four_eyes` recorded (`record_setting/1`) when that record says the same and was a
  change. `since` is `nil` when it says otherwise, when it was the first one recorded, which does
  not say since when it held, or when there is none.
  """
  @spec setting() :: %{on: boolean(), since: DateTime.t() | nil}
  def setting do
    current = four_eyes?()

    since =
      case last_setting() do
        %Audit.Event{details: %{"four_eyes" => ^current, "was" => was}, occurred_at: at}
        when is_boolean(was) ->
          at

        _other ->
          nil
      end

    %{on: current, since: since}
  end

  # Recorded by the governance plane only: no person's or workload's decision is one of these.
  # priv/repo/migrations/20261020120000 indexes it.
  defp last_setting do
    Repo.one(
      from e in Audit.Event,
        where:
          e.action == "installation.four_eyes" and e.outcome == :allowed and
            e.via == :governance and is_nil(e.actor_id),
        order_by: [desc: e.occurred_at, desc: e.id],
        limit: 1
    )
  end

  @doc """
  Asks to promote the candidate `candidate_id` of the application `name` to the production
  environment `environment_name`, as a decision of `scope`. With `replace: id`, the request
  someone else made there, when it is still `id`, is withdrawn by this one. See the module's
  documentation.
  """
  @spec request(Scope.t() | nil, String.t(), String.t(), String.t(), keyword()) ::
          {:ok, Promotion.t()} | {:error, refusal()}
  def request(scope, name, candidate_id, environment_name, opts \\ [])
      when is_binary(name) and is_binary(candidate_id) and is_binary(environment_name) do
    # Only an id names a request: anything else replaces nothing, and never reaches the record.
    replace =
      case Ecto.UUID.cast(Keyword.get(opts, :replace)) do
        {:ok, id} -> id
        :error -> nil
      end

    # D-132: a request that breaks its readers on purpose says why.
    break = Keyword.get(opts, :break)

    with :ok <- break_reason(break),
         {:ok, application} <- application(name),
         {:ok, environment} <- environment(environment_name),
         {:ok, candidate} <- deployment_of(application, candidate_id),
         {:ok, parsed} <- parsed(candidate.manifest_version) do
      at = {:application, application.id, environment.id}

      details = %{
        "application" => application.name,
        "environment" => environment.name,
        "candidate_id" => candidate.id,
        "image" => candidate.image,
        "replace" => replace,
        "break_reason" => break
      }

      entry = [capability: @deploy, scope: at, details: details]

      # Who asks, and for what, before production's refusals are worked out, let alone told.
      checked = may_request(scope, application, environment, candidate, at)

      with :ok <- checked(scope, "promotion.request", entry, checked),
           do:
             refused_or_decided(
               scope,
               entry,
               {application, environment, candidate, parsed, at},
               %{replace: replace, break: break}
             )
    end
  end

  defp break_reason(nil), do: :ok

  defp break_reason(reason) do
    case Promotion.reason_changeset(:break_reason, reason) do
      %{valid?: true} -> :ok
      _invalid -> {:error, :invalid_break_reason}
    end
  end

  # Said with its reasons before the decision, which checks again under the application's lock.
  defp refused_or_decided(
         scope,
         entry,
         {application, environment, candidate, parsed, _at} = it,
         asked
       ) do
    readers = ReaderCheck.check(environment.id, application, candidate)

    case refusals(scope, environment, application, parsed, readers, asked.break) do
      [] -> scope |> decide_request(entry, it, asked) |> told()
      refusals -> would_be_refused(scope, entry, refusals, environment, readers)
    end
  end

  # D-105, D-132: what production would refuse of the deployment, and the readers the promotion
  # breaks unless it breaks them on purpose.
  defp refusals(scope, environment, application, parsed, readers, break) do
    Deployments.refusals(environment, application, parsed) ++
      if break, do: [], else: Readers.refusals(scope, environment, readers)
  end

  defp may_request(scope, application, environment, candidate, at) do
    with :ok <- person(scope),
         :ok <- allowed(scope, @deploy, at),
         :ok <- production(environment),
         {:ok, _candidate} <- candidate(application, candidate.id, :unlocked),
         do: :ok
  end

  defp may_approve(scope, at) do
    with :ok <- person(scope), do: allowed(scope, @approve, at)
  end

  # A refusal decided before the decision's transaction, recorded as `Ehos.Audit.decide/4` would.
  defp checked(scope, action, entry, checked) do
    case checked do
      :ok ->
        :ok

      {:error, reason} ->
        _ = Audit.refused(scope, action, reason, entry)
        {:error, reason}

      {:error, reason, more} ->
        details = Map.merge(Keyword.get(entry, :details, %{}), Keyword.get(more, :details, %{}))
        _ = Audit.refused(scope, action, reason, Keyword.put(entry, :details, details))
        {:error, reason}
    end
  end

  defp decide_request(scope, entry, it, asked, again? \\ false)

  defp decide_request(
         scope,
         entry,
         {application, environment, candidate, parsed, at} = it,
         asked,
         again?
       ) do
    decided =
      scope
      |> Audit.decide("promotion.request", entry, fn ->
        requested(scope, {application, environment, candidate, parsed, at}, asked)
      end)
      |> mailed()

    case decided do
      # Named, so the caller can review it and say it is the one they replace. Read after the
      # decision, it is the one waiting now, which may have replaced the one that refused; one
      # decided meanwhile leaves none, and the request is made again, once.
      {:error, :already_requested} ->
        case {waiting_there(application, environment), again?} do
          {[waiting | _], _again?} -> {:error, {:already_requested, waiting.id}}
          {[], false} -> decide_request(scope, entry, it, asked, true)
          {[], true} -> {:error, {:already_requested, nil}}
        end

      # Production changed between the two checks; when it changed back, the record has the reasons.
      {:error, :would_be_refused} ->
        readers = ReaderCheck.check(environment.id, application, candidate)

        case refusals(scope, environment, application, parsed, readers, asked.break) do
          [] -> {:error, :would_be_refused}
          refusals -> {:error, {:would_be_refused, refusals}}
        end

      decided ->
        decided
    end
  end

  # D-151: a request that made a promotion tells the people it waits for, once it committed; the
  # one already waiting was told when it was made.
  defp mailed({:ok, {:made, promotion}}) do
    :ok = WaitingMail.mail(promotion)
    {:ok, promotion}
  end

  defp mailed({:ok, {:waiting, promotion}}), do: {:ok, promotion}
  defp mailed(refused), do: refused

  defp would_be_refused(scope, entry, refusals, environment, readers) do
    details =
      &Map.merge(&1, %{
        "refusals" => recorded_refusals(refusals, environment, readers),
        "readers" => Readers.recorded(scope, environment, readers)
      })

    _ =
      Audit.refused(
        scope,
        "promotion.request",
        :would_be_refused,
        Keyword.update!(entry, :details, details)
      )

    {:error, {:would_be_refused, refusals}}
  end

  defp requested(scope, {application, environment, candidate, parsed, at}, asked) do
    with :ok <- bindings_held(),
         :ok <- person(scope),
         :ok <- allowed(scope, @deploy, at),
         :ok <- production(environment),
         # As a deployment does: the environment's row shared first, so a removal waits for the
         # request or is seen by it (D-58), then the application's.
         {:ok, environment} <- current(environment),
         _application = Applications.lock_application(application.id),
         {:ok, candidate} <- candidate(application, candidate.id, :locked),
         readers = ReaderCheck.check(environment.id, application, candidate),
         :ok <- would_be_allowed(scope, environment, application, parsed, readers, asked.break) do
      in_force = Applications.version_in_force(application, environment)
      waiting = waiting_there(application, environment)

      asked = Map.put(asked, :readers, readers)

      case Enum.find(
             waiting,
             &(again?(&1, scope, candidate, in_force && in_force.digest) and
                 same_break?(&1, asked))
           ) do
        %Promotion{} = same ->
          {:ok, {:waiting, same},
           details: %{"promotion_id" => same.id, "already_waiting" => true}}

        nil ->
          replacing(
            scope,
            {application, environment, candidate},
            waiting,
            in_force,
            asked
          )
      end
    end
  end

  # #649: someone else's request that could still be approved is withdrawn only when asked to.
  defp replacing(scope, it, waiting, in_force, asked) do
    others = Enum.filter(waiting, &others?(&1, scope, in_force && in_force.digest))

    # One waits at most (`promotions_one_requested_index`): the one the caller was shown.
    if Enum.all?(others, &(&1.id == asked.replace)),
      do: new_request(scope, it, waiting, in_force, asked),
      else: {:error, :already_requested, details: %{"waiting" => Enum.map(others, & &1.id)}}
  end

  # D-105, #649: the requests waiting for the application there; under its lock when a request
  # decides, and after the decision to name the one waiting.
  defp waiting_there(application, environment) do
    Repo.all(
      from p in Promotion,
        where:
          p.application_id == ^application.id and p.environment_id == ^environment.id and
            p.state == :requested
    )
  end

  # The same person asking again for the same candidate, with production as it was.
  defp again?(promotion, scope, candidate, in_force_digest) do
    promotion.requested_by_id == scope.person.id and promotion.candidate_id == candidate.id and
      promotion.in_force_digest == in_force_digest
  end

  # Someone else's request that could still be approved, as far as production goes.
  defp others?(promotion, scope, in_force_digest) do
    promotion.requested_by_id != scope.person.id and promotion.in_force_digest == in_force_digest
  end

  defp new_request(scope, {application, environment, candidate}, waiting, in_force, asked) do
    now = DateTime.utc_now()
    ids = Enum.map(waiting, & &1.id)

    # D-105: a newer request withdraws the older ones, so one waits per application there.
    {_count, withdrew} =
      Repo.update_all(
        from(p in Promotion, where: p.id in ^ids and p.state == :requested, select: p.id),
        set: [
          state: :withdrawn,
          reason: "a newer promotion was requested",
          decided_by_id: scope.person.id,
          decided_at: now,
          updated_at: now
        ]
      )

    promotion =
      Repo.insert!(%Promotion{
        application_id: application.id,
        candidate_id: candidate.id,
        environment_id: environment.id,
        manifest_version_id: candidate.manifest_version_id,
        image: candidate.image,
        image_digest: candidate.image_digest,
        manifest_digest: candidate.manifest_digest,
        authority_digest: candidate.authority_digest,
        in_force_digest: in_force && in_force.digest,
        # D-146: what its review compares the candidate with; the version alone names no image.
        in_force_deployment_id: in_force_deployment_id(application, environment),
        state: :requested,
        requested_by_id: scope.person.id,
        # D-132: a break on purpose of nothing is an ordinary request.
        break_reason: broken_on_purpose(asked),
        breaks_readers: if(asked.break, do: Readers.broken_readers(asked.readers), else: [])
      })

    {:ok, {:made, promotion},
     details: %{
       "promotion_id" => promotion.id,
       "candidate_environment" => candidate.environment.name,
       "in_force" => promotion.in_force_digest,
       "withdrew" => withdrew,
       "readers" => Readers.recorded(scope, environment, asked.readers)
     }}
  end

  # D-132: a request is the one waiting only when it breaks the same readers for the same reason.
  defp same_break?(promotion, asked) do
    reason = broken_on_purpose(asked)

    promotion.break_reason == reason and
      (is_nil(reason) or promotion.breaks_readers == Readers.broken_readers(asked.readers))
  end

  defp broken_on_purpose(%{break: nil}), do: nil

  defp broken_on_purpose(%{break: reason, readers: readers}),
    do: if(Readers.broken_readers(readers) == [], do: nil, else: reason)

  defp would_be_allowed(scope, environment, application, parsed, readers, break) do
    case refusals(scope, environment, application, parsed, readers, break) do
      [] ->
        :ok

      refusals ->
        {:error, :would_be_refused,
         details: %{
           "refusals" => recorded_refusals(refusals, environment, readers),
           "readers" => Readers.recorded(scope, environment, readers)
         }}
    end
  end

  # D-132: the audit record, which a holder of `ehos.audit.read` on the application reads, keeps
  # the readers' sentences naming none of them; `"readers"` has the ids the person may see.
  defp recorded_refusals(refusals, environment, readers) do
    Enum.reject(refusals, &Readers.refusal?/1) ++
      if Enum.any?(refusals, &Readers.refusal?/1),
        do: Readers.refusals(nil, environment, readers),
        else: []
  end

  @doc """
  Approves the promotion `id`, as a decision of `scope`, which decides production's deployment and
  then writes its objects. See the module's documentation.

  `{:ok, promotion}` with the deployment it decided as its `deployment`, whatever the cluster did
  with it: the deployment's own state says. A candidate no longer active refuses the approval as
  `:candidate_gone`, and withdraws the promotion.
  """
  @spec approve(Scope.t() | nil, String.t()) :: {:ok, Promotion.t()} | {:error, refusal()}
  def approve(scope, id) when is_binary(id) do
    with {:ok, promotion} <- promotion(id),
         at = at(promotion),
         :ok <-
           checked(scope, "promotion.approve", entry(promotion, @approve), may_approve(scope, at)),
         {:ok, parsed} <- parsed(promotion.manifest_version),
         :ok <- secrets_available(scope, promotion, parsed) do
      decided =
        Audit.decide(scope, "promotion.approve", entry(promotion, @approve, parsed), fn ->
          approved(scope, promotion, parsed, at)
        end)

      case decided do
        {:ok, {approved, deployment}} ->
          {_result, deployment} = moved(Deployments.realise_promoted(deployment))
          told({:ok, %{approved | deployment: deployment}})

        # Nobody decided it: the candidate went, so the governance plane withdraws it.
        {:error, :candidate_gone} ->
          withdrawn_gone(promotion)

        {:error, :would_be_refused} ->
          breaks_readers(scope, promotion)

        refused ->
          refused
      end
    end
  end

  # D-132: the readers it breaks, said again outside the lock; when production changed back
  # meanwhile, the record has them.
  defp breaks_readers(scope, promotion) do
    outcome =
      ReaderCheck.check(promotion.environment_id, promotion.application, promotion.candidate)

    # A break on purpose is refused for the readers it did not break when it was asked for.
    unasked =
      if promotion.break_reason,
        do: %{
          outcome
          | broken: Enum.reject(outcome.broken, &(&1.reader.id in promotion.breaks_readers))
        },
        else: outcome

    case Readers.refusals(scope, promotion.environment, unasked) do
      [] -> {:error, :would_be_refused}
      refusals -> {:error, {:would_be_refused, refusals}}
    end
  end

  defp withdrawn_gone(promotion) do
    {:ok, _withdrawn} =
      Repo.transact(fn -> {:ok, withdraw_with_candidates([promotion.candidate_id])} end)

    :ok = decided(promotion.application_id)
    {:error, :candidate_gone}
  end

  defp moved({:ok, deployment}), do: {:ok, deployment}
  defp moved({:error, {_reason, deployment}}), do: {:error, deployment}

  defp approved(scope, promotion, parsed, at) do
    four_eyes = four_eyes?()

    with :ok <- bindings_held(),
         :ok <- person(scope),
         :ok <- allowed(scope, @approve, at),
         :ok <- still_requested(promotion),
         {:ok, candidate} <- still_active(promotion),
         self_approved = scope.person.id in [candidate.deployed_by_id, promotion.requested_by_id],
         :ok <- four_eyes(four_eyes, self_approved),
         {:ok, requester} <- requester(promotion, at),
         {:ok, deployment, entry} <-
           Deployments.decide_promoted(
             requester,
             scope,
             promotion.environment,
             promotion.image,
             parsed,
             promotion.in_force_digest,
             candidate,
             &readers_hold(scope, promotion, candidate, &1)
           ),
         {:ok, approved} <-
           decided(promotion, :approved,
             decided_by_id: scope.person.id,
             four_eyes: four_eyes,
             self_approved: self_approved,
             deployment_id: deployment.id
           ) do
      details =
        Map.merge(Keyword.get(entry, :details, %{}), %{
          "promotion_id" => promotion.id,
          "four_eyes" => four_eyes,
          "self_approved" => self_approved
        })

      {:ok, {approved, deployment}, scope: at, details: details}
    end
  end

  # D-132: run by the deployment's decision under the environment's lock, so it sees every
  # deployment decided there before it. A break on purpose is approved only by someone who may
  # approve the promotions of every application it breaks.
  defp readers_hold(scope, promotion, candidate, environment) do
    outcome = ReaderCheck.check(environment.id, promotion.application, candidate)
    recorded = Readers.recorded(scope, environment, outcome)

    case Readers.broken_readers(outcome) do
      [] ->
        {:ok, %{"readers" => recorded}}

      broken ->
        cond do
          # A reader the request did not break, and its requester never saw, is not broken under
          # its reason.
          is_nil(promotion.break_reason) or broken -- promotion.breaks_readers != [] ->
            {:error, :would_be_refused,
             details: %{
               "refusals" => Readers.refusals(nil, environment, outcome),
               "readers" => recorded
             }}

          Readers.approves_each?(scope, environment, broken) ->
            {:ok, %{"readers" => recorded, "break_reason" => promotion.break_reason}}

          true ->
            {:error, :readers_not_held, details: %{"readers" => recorded}}
        end
    end
  end

  # D-105: four eyes keeps the candidate's deployer and the requester from approving; without it,
  # they may, and the approval says it was theirs.
  defp four_eyes(true, true), do: {:error, :self_approval}
  defp four_eyes(_four_eyes, _self_approved), do: :ok

  # The production deployment is the requester's, who must still hold what deploying there needs:
  # their refusal, not the approver's.
  defp requester(%Promotion{requested_by_id: id}, at) do
    with %Person{} = person <- Repo.get(Person, id),
         true <- Authority.allowed?(person, @deploy, at) do
      {:ok, Scope.for_person(person)}
    else
      _no_longer -> {:error, :requester_cannot_deploy}
    end
  end

  # The candidate is read under a share lock, so a teardown that would withdraw it waits for the
  # approval, or is seen by it.
  defp still_active(promotion) do
    case Repo.one(
           from d in Deployment,
             where: d.id == ^promotion.candidate_id,
             lock: "FOR SHARE"
         ) do
      %Deployment{state: :active} = candidate -> {:ok, candidate}
      _gone -> {:error, :candidate_gone}
    end
  end

  defp still_requested(promotion) do
    case Repo.one(
           from p in Promotion,
             where: p.id == ^promotion.id,
             select: p.state
         ) do
      :requested -> :ok
      _decided -> {:error, :not_requested}
    end
  end

  @doc """
  Refuses the promotion `id` with `reason`, at most 1024 characters, as a decision of `scope`, who
  holds `ehos.release.approve` there.
  """
  @spec refuse(Scope.t() | nil, String.t(), term()) ::
          {:ok, Promotion.t()} | {:error, refusal()}
  def refuse(scope, id, reason) when is_binary(id) do
    with {:ok, promotion} <- promotion(id) do
      Audit.decide(scope, "promotion.refuse", entry(promotion, @approve), fn ->
        refused(scope, promotion, reason)
      end)
      |> told()
    end
  end

  defp refused(scope, promotion, reason) do
    with :ok <- bindings_held(),
         :ok <- person(scope),
         :ok <- allowed(scope, @approve, at(promotion)),
         {:ok, reason} <- reason(reason),
         {:ok, refused} <-
           decided(promotion, :refused, decided_by_id: scope.person.id, reason: reason) do
      {:ok, refused, details: %{"promotion_id" => promotion.id, "reason" => reason}}
    end
  end

  @doc """
  Withdraws the promotion `id`, as a decision of `scope`: its requester, or a holder of
  `ehos.application.deploy` there.
  """
  @spec withdraw(Scope.t() | nil, String.t()) :: {:ok, Promotion.t()} | {:error, refusal()}
  def withdraw(scope, id) when is_binary(id) do
    with {:ok, promotion} <- promotion(id) do
      Audit.decide(scope, "promotion.withdraw", entry(promotion, @deploy), fn ->
        withdrawn(scope, promotion)
      end)
      |> told()
    end
  end

  defp withdrawn(scope, promotion) do
    with :ok <- bindings_held(),
         :ok <- person(scope),
         :ok <- requester_or(scope, promotion),
         {:ok, withdrawn} <-
           decided(promotion, :withdrawn,
             decided_by_id: scope.person.id,
             reason: withdrawn_by(scope, promotion)
           ) do
      {:ok, withdrawn, details: %{"promotion_id" => promotion.id}}
    end
  end

  # Who withdrew it is `decided_by`; the reason says only in which capacity, never an address.
  defp withdrawn_by(%Scope{person: %{id: id}}, %Promotion{requested_by_id: id}),
    do: "withdrawn by its requester"

  defp withdrawn_by(_scope, _promotion), do: "withdrawn by someone who may deploy there"

  defp requester_or(%Scope{person: %{id: id}}, %Promotion{requested_by_id: id}), do: :ok
  defp requester_or(scope, promotion), do: allowed(scope, @deploy, at(promotion))

  @doc """
  Withdraws every requested promotion of the candidates `candidate_ids`, which are no longer
  active: superseded, or taken down with their environment (D-100, D-105). Call it inside the
  transaction that moved them. Each withdrawal is recorded as `scope`'s, the governance plane's
  when nobody made it. Returns the promotions withdrawn.
  """
  @spec withdraw_with_candidates([Ecto.UUID.t()], Scope.t() | nil) :: [Promotion.t()]
  def withdraw_with_candidates(candidate_ids, scope \\ Scope.governance())

  def withdraw_with_candidates([], _scope), do: []

  def withdraw_with_candidates(candidate_ids, scope) do
    now = DateTime.utc_now()

    {_count, withdrawn} =
      Repo.update_all(
        from(p in Promotion,
          where: p.candidate_id in ^candidate_ids and p.state == :requested,
          select: p
        ),
        set: [
          state: :withdrawn,
          reason: "the candidate is no longer active",
          decided_at: now,
          updated_at: now
        ]
      )

    for promotion <- withdrawn do
      %Ehos.Audit.Event{} =
        Audit.allowed!(scope, "promotion.withdraw",
          capability: @deploy,
          scope: at(promotion),
          details: %{"promotion_id" => promotion.id, "reason" => promotion.reason}
        )
    end

    withdrawn
  end

  @doc """
  Subscribes the caller to the decisions on the promotions of the application `application_id`.
  Each arrives once it has committed as `{Ehos.Promotions, :decided, application_id}` (#805): a
  request, approval, refusal or withdrawal a person makes, a withdrawal because the candidate an
  approval found was gone, and those an ephemeral environment's teardown makes. One because its
  candidate was superseded comes as that candidate's move (`Ehos.Deployments.subscribe/1`).
  """
  @spec subscribe(Ecto.UUID.t()) :: :ok | {:error, term()}
  def subscribe(application_id) when is_binary(application_id),
    do: Phoenix.PubSub.subscribe(Ehos.PubSub, topic(application_id))

  @doc """
  Tells whoever follows the promotions of `application_id` that something was decided on them,
  once it has committed: for a caller that withdrew them inside a transaction of its own.
  """
  @spec decided(Ecto.UUID.t()) :: :ok
  def decided(application_id) when is_binary(application_id) do
    # What was decided stands whether or not anyone hears of it, as a deployment's move does.
    _sent =
      Phoenix.PubSub.broadcast(
        Ehos.PubSub,
        topic(application_id),
        {__MODULE__, :decided, application_id}
      )

    :ok
  end

  defp topic(application_id), do: "promotions:application:#{application_id}"

  # A decision that committed is told to whoever follows the application's promotions.
  defp told({:ok, %Promotion{application_id: application_id}} = result) do
    :ok = decided(application_id)
    result
  end

  defp told(refused), do: refused

  # A move made only from `requested`, so of two decisions one moves it, and the other is refused.
  defp decided(promotion, state, set) do
    now = DateTime.utc_now()

    case Repo.update_all(
           from(p in Promotion,
             where: p.id == ^promotion.id and p.state == :requested,
             select: p
           ),
           set: [state: state, decided_at: now, updated_at: now] ++ set
         ) do
      {1, [moved]} -> {:ok, moved}
      {0, []} -> {:error, :not_requested}
    end
  end

  @typedoc """
  What an application's page and `GET /api/v1/applications/:name/promotions` show:

  - `candidates`, each active deployment in an ephemeral environment of the application, with its
    environment, image, digests, who deployed it and the addresses of its public entries;
  - `production`, the production environments it may be promoted to;
  - `promotions`, newest first, at most `limit`, each with who requested and who decided it;
  - `waiting`, every promotion still requested, at most one per production environment, each with
    who requested it and whether the version in force has moved past it (`stale`), so the console
    leads to it however old it is (#649);
  - `four_eyes`, whether the installation keeps deployers from approving.
  """
  @type overview :: %{
          candidates: [map()],
          production: [Environment.t()],
          promotions: [map()],
          waiting: [map()],
          way: %{Ecto.UUID.t() => way()},
          four_eyes: boolean()
        }

  @typedoc """
  Where the application is on its way to one production environment (#802): the step its newest
  attempt is at, and whether production runs a version a promotion brought.

  The steps are `:deployed`, a deployment to one of its ephemeral environments not yet active;
  `:candidate`, one active there; `:requested`, a promotion asked for; `:approved`, approved, its
  production deployment still starting; and `:in_production`, production running a promoted
  image and manifest, active, as a rotation of its secrets keeps them. `:none` is no step.

  An attempt is newer than what production runs: a deployment decided after the candidate that
  version was promoted from, of another image or manifest. A promotion asked for, or approved and
  starting, is the newest attempt; one refused, withdrawn, or whose production deployment did not
  start, is over. Whether production runs a version, and whether an approved one is starting
  there, is told only to someone who acts in that environment, as a promotion's review tells
  production's version (D-105); to anyone else `known` is false, and an approved promotion is
  shown approved until a candidate decided after its own is the next attempt.
  """
  @type way :: %{
          at: :none | :deployed | :candidate | :requested | :approved | :in_production,
          in_production: boolean(),
          known: boolean()
        }

  @history_limit 50

  @doc "The most promotions `overview/3` lists."
  @spec history_limit() :: pos_integer()
  def history_limit, do: @history_limit

  @doc """
  The application `name`'s candidates and promotions, for someone who holds
  `ehos.application.deploy`, `ehos.application.register` or `ehos.release.approve` anywhere in it.
  A refusal is recorded as `promotion.read`; an allowed read is not.
  """
  @spec overview(Scope.t() | nil, String.t(), keyword()) ::
          {:ok, overview()} | {:error, :forbidden | :not_found}
  def overview(scope, name, opts \\ []) when is_binary(name) do
    limit = Keyword.get(opts, :limit, @history_limit)

    with {:ok, application} <- application(name) do
      if reads?(scope, application) do
        {:ok, read_overview(scope, application, limit)}
      else
        _ =
          Audit.refused(scope, "promotion.read", :forbidden,
            capability: @deploy,
            scope: {:application, application.id},
            details: %{"application" => application.name}
          )

        {:error, :forbidden}
      end
    end
  end

  @typedoc """
  What an approver reads before deciding (D-105):

  - `promotion`, with its application, environments and candidate;
  - `in_force`, the digest of the version in force in production now, and `changed`, whether it
    is no longer the one at the request, which refuses the approval;
  - `compare`, GitHub's comparison of production's deployment in force when it was asked for, the
    newest pending, starting or active, or what runs now if that one never ran, with the candidate,
    `%{url: url, missing: []}`, or `%{url: nil, missing: reasons}`: `in_force` or `candidate` for
    one that names no commit GitHub's token gave, `same_repository`, or `in_force_unknown` when EHOS
    does not know that deployment; nil when nothing was in force (D-146);
  - `authority`, `"unchanged"` or `"changed"` against it, or, once the promotion is decided,
    against the version in force when it was asked for (`in_force_digest`), with `diff` and
    `described` as `Ehos.Applications.review_named/4` shows them, and `register`, whether approving also
    needs `ehos.application.register` there and whether the reader holds it (P-6);
  - `refusals`, why production's deployment would be refused today, but for authority, the readers
    it would break among them unless it breaks them on purpose (D-132);
  - `breaks`, the readers a break on purpose breaks today, and `breaks_held`, whether the reader of
    the review holds `ehos.release.approve` for each application it breaks;
  - `readers_said`, what the check of the readers says without refusing;
  - `four_eyes`, the installation's setting, and `self`, whether the reader deployed the candidate
    or asked for the promotion;
  - `approve?` and `withdraw?`, whether the reader may approve or refuse it, and withdraw it;
  - `candidate_active`, whether the candidate still runs, and `addresses`, where to try it while it
    does, as the overview lists them;
  - `compute`, the CPU and memory the candidate's containers ask for, nil when it names none
    (D-143); whether production has room for it is among `refusals`;
  - `mail_relay`, of the hosts outside the installation it adds there, those that are the
    installation's mail relay, as `Ehos.Mail.Relay` finds them while it waits for a decision
    (D-141); empty to someone who does not act there and once it is decided.
  """
  @type review :: map()

  @doc """
  What deciding the promotion `id` would bind to, for someone who may read the application's
  promotions, as `overview/3` says; with `application_id`, only a promotion of that application.
  Production's side (its version, the authority against it, its refusals) is told only to someone
  who holds `ehos.release.approve`, `ehos.application.deploy` or `ehos.application.register`
  there. Decides nothing and records nothing but a refusal (`promotion.read`).
  """
  @spec review(Scope.t() | nil, term(), Ecto.UUID.t() | nil) ::
          {:ok, review()} | {:error, :forbidden | :not_found}
  def review(scope, id, application_id \\ nil)

  def review(scope, id, application_id) when is_binary(id) do
    with {:ok, promotion} <- promotion(id),
         :ok <- of(promotion, application_id) do
      if reads?(scope, promotion.application) do
        {:ok, reviewed(scope, promotion)}
      else
        _ =
          Audit.refused(scope, "promotion.read", :forbidden,
            capability: @deploy,
            scope: {:application, promotion.application_id},
            details: %{"promotion_id" => promotion.id}
          )

        {:error, :forbidden}
      end
    end
  end

  def review(_scope, _id, _application_id), do: {:error, :not_found}

  # A page about one application reviews only its promotions.
  defp of(_promotion, nil), do: :ok
  defp of(%Promotion{application_id: id}, id), do: :ok
  defp of(_promotion, _application_id), do: {:error, :not_found}

  defp reviewed(scope, promotion) do
    at = at(promotion)
    person = scope && scope.person
    approve? = Authority.allowed?(person, @approve, at)

    # Production's version, its authority against the candidate's and why it would refuse: told
    # only to someone who acts there, as a request and a preview tell them (D-105).
    there? =
      approve? or Authority.allowed?(person, @deploy, at) or
        Authority.allowed?(person, @register, at)

    self =
      person != nil and
        person.id in [promotion.candidate.deployed_by_id, promotion.requested_by_id]

    %{
      promotion: promotion,
      there?: there?,
      four_eyes: four_eyes?(),
      self: self,
      approve?: approve?,
      # Whether the candidate runs is the application's, which its overview lists to every reader.
      candidate_active: promotion.candidate.state == :active,
      # #764: where to try it, beside the decision, as the overview lists it while it runs.
      addresses: candidate_addresses(promotion),
      # D-143: what its containers ask for, as the candidate's spec carries it.
      compute: compute(promotion.candidate),
      withdraw?:
        person != nil and
          (person.id == promotion.requested_by_id or Authority.allowed?(person, @deploy, at))
    }
    |> Map.merge(if there?, do: production_side(scope, promotion, at), else: unseen())
    |> approvable()
  end

  defp compute(%{spec: %{"compute" => %{} = compute}}),
    do: %EhosYaml.Compute{cpu: compute["cpu"], memory: compute["memory"]}

  defp compute(_candidate), do: nil

  defp candidate_addresses(%Promotion{candidate: %{state: :active} = candidate} = promotion),
    do:
      Deployments.addresses_of(
        %{candidate | manifest_version: promotion.manifest_version},
        promotion.application,
        candidate.environment
      )

  defp candidate_addresses(_promotion), do: []

  defp unseen do
    %{
      in_force: nil,
      changed: false,
      compare: nil,
      changes: nil,
      authority: nil,
      diff: nil,
      described: nil,
      register: %{needed: false, held: false},
      refusals: [],
      readers_said: [],
      breaks: [],
      breaks_held: false,
      requester_can_deploy: nil,
      mail_relay: []
    }
  end

  # The added hosts are `host:port`; a DNS name holds no colon, so the colon splits them.
  defp relay_added(_added, false = _requested?), do: []

  defp relay_added(added, true = _requested?) do
    added
    |> Enum.map(fn hostport ->
      [host, port] = String.split(hostport, ":", parts: 2)
      %{host: host, port: String.to_integer(port)}
    end)
    |> MailRelay.mark()
    |> Enum.filter(& &1.mail_relay)
    |> Enum.map(&"#{&1.host}:#{&1.port}")
  end

  defp production_side(scope, promotion, at) do
    person = person_of(scope)
    application = promotion.application
    environment = promotion.environment
    in_force = Applications.version_in_force(application, environment)
    requested? = promotion.state == :requested
    # #689: what a decision changes is told against the version in force when it was asked for;
    # once approved, the one in force now is the promoted version itself.
    asked = if requested?, do: in_force, else: in_force_when_asked(promotion)
    from = asked && ManifestVersion.authority(asked)
    to = ManifestVersion.authority(promotion.manifest_version)
    authority = Applications.authority_change(asked, promotion.authority_digest)

    readers = readers_side(scope, promotion, requested?)

    refusals =
      if requested? do
        {:ok, parsed} = parsed(promotion.manifest_version)
        Deployments.refusals(environment, application, parsed) ++ readers.refused
      else
        []
      end

    diff = Applications.diff(from, to)
    # Only a deployment moves the version in force in production, another promotion's (D-154): a
    # request it overtook is told so.
    changed? = requested? and (in_force && in_force.digest) != promotion.in_force_digest
    {compare, changes} = compare(promotion, requested?, changed?)

    %{
      in_force: in_force && in_force.digest,
      changed: changed?,
      compare: compare,
      changes: changes,
      authority: authority,
      diff: diff,
      # D-141: of the hosts it adds there, those that are the installation's mail relay, looked up
      # while it waits for a decision, so a review that refreshes does not ask again once decided.
      mail_relay: relay_added(diff.egress_added, requested?),
      described: Applications.described_diff(from, to),
      # Whether approving needs it: false once the promotion is decided.
      register: %{
        needed: requested? and authority == "changed",
        held: Authority.allowed?(person, @register, at)
      },
      refusals: refusals,
      readers_said: readers.said,
      breaks: readers.breaks,
      breaks_held: readers.held,
      # Asked only of a promotion that waits: nil once it is decided.
      requester_can_deploy: requested? && match?({:ok, _}, requester(promotion, at))
    }
  end

  # D-132: the readers it would break and what the check cannot tell, worked out now for this
  # reader of the promotion while it waits: refused unless it breaks them on purpose, and then
  # whether the reader of the review may approve that.
  defp readers_side(scope, %Promotion{environment: environment} = promotion, requested?) do
    readers =
      if requested?,
        do: ReaderCheck.check(environment.id, promotion.application, promotion.candidate),
        else: ReaderCheck.none()

    # A break on purpose breaks the readers it named when it was asked for; any other it would
    # break refuses it, as its approval does.
    {asked, unasked} =
      if promotion.break_reason,
        do: Enum.split_with(readers.broken, &(&1.reader.id in promotion.breaks_readers)),
        else: {[], readers.broken}

    %{said: said} = Readers.told(scope, environment, readers)

    %{
      refused: Readers.refusals(scope, environment, %{readers | broken: unasked}),
      breaks: Readers.refusals(scope, environment, %{readers | broken: asked}),
      said: said,
      held: Readers.approves_each?(scope, environment, Readers.broken_readers(readers))
    }
  end

  defp person_of(%Scope{person: person}), do: person
  defp person_of(_scope), do: nil

  # D-146, #1012: GitHub's comparison of production's deployment with the candidate, from the
  # commits GitHub's token named for each, or what is missing to make it. Nil when nothing ran in
  # production to compare with.
  # With it, the commits between the two as the candidate's build stated them (`changes/2`), or nil.
  defp compare(promotion, requested?, changed?) do
    case in_force_deployment(promotion, requested?, changed?) do
      :none ->
        {nil, nil}

      :unknown ->
        # Whether the candidate names a commit is told as well: it lacks one whatever ran.
        {:error, missing} = Source.compare(nil, promotion.candidate.source)

        {%{
           url: nil,
           missing: ["in_force_unknown" | if(:to in missing, do: ["candidate"], else: [])]
         }, nil}

      in_force ->
        case Source.compare(in_force.source, promotion.candidate.source) do
          {:ok, url} ->
            {%{url: url, missing: []}, changes(in_force.source, promotion.candidate)}

          {:error, missing} ->
            {%{url: nil, missing: Enum.map(missing, &missing/1)}, nil}
        end
    end
  end

  # D-146: once the link above is made, the candidate's commit and the commits its build stated
  # before it, down to the one production runs, each titled as the run stated it, newest first; nil
  # when production's commit is not among them, or the candidate was made from no pipeline's
  # build. Empty when the candidate runs production's commit.
  #
  # The commits are in the order the run stated them, newest first along first parents (D-146), so
  # on a branch merged by pull requests each is one pull request's merge; each commit once.
  defp changes(%{"commit" => running}, %Deployment{build: %Build{run_id: run_id} = build})
       when is_integer(run_id) do
    stated = build.stated || %{}

    listed =
      ([%{commit: build.commit, title: stated["title"]}] ++
         for(
           %{"commit" => commit} = before <- stated["commits"] || [],
           do: %{commit: commit, title: before["title"]}
         ))
      |> Enum.uniq_by(& &1.commit)

    case Enum.find_index(listed, &(&1.commit == running)) do
      nil -> nil
      index -> Enum.take(listed, index)
    end
  end

  # A candidate read without its build would read as one made from files: refused rather than told.
  defp changes(_running, %Deployment{build: %Ecto.Association.NotLoaded{}, build_id: id})
       when is_binary(id),
       do: raise(ArgumentError, "a promotion is reviewed with its candidate's build preloaded")

  defp changes(_running, _candidate), do: nil

  # The deployment kept when it was asked for. While none is kept, the one running now, but only
  # while it waits and production has not moved since: once approved, that is its own deployment,
  # the candidate compared with itself. `:unknown` when one ran then that is not known now.
  # #1015: one kept while pending or starting that then failed, or was withdrawn, never ran: while
  # the promotion waits and production has not moved, what runs now; once decided, unknown.
  defp in_force_deployment(
         %Promotion{in_force_deployment: %Deployment{state: state}} = promotion,
         requested?,
         changed?
       )
       when state in [:failed, :withdrawn] do
    (requested? and not changed? and running(promotion.application, promotion.environment)) ||
      :unknown
  end

  defp in_force_deployment(
         %Promotion{in_force_deployment: %Deployment{} = kept},
         _requested?,
         _changed?
       ),
       do: kept

  # A kept one read without its preload would fall to what runs now: refused rather than told.
  defp in_force_deployment(
         %Promotion{
           in_force_deployment: %Ecto.Association.NotLoaded{},
           in_force_deployment_id: id
         },
         _requested?,
         _changed?
       )
       when is_binary(id),
       do: raise(ArgumentError, "a promotion is reviewed with its in-force deployment preloaded")

  defp in_force_deployment(%Promotion{in_force_digest: nil} = promotion, requested?, changed?) do
    running =
      requested? and not changed? and running(promotion.application, promotion.environment)

    running || :none
  end

  defp in_force_deployment(promotion, true = _requested?, false = _changed?),
    do: running(promotion.application, promotion.environment) || :unknown

  defp in_force_deployment(_promotion, _requested?, _changed?), do: :unknown

  defp missing(:from), do: "in_force"
  defp missing(:to), do: "candidate"
  defp missing(:repository), do: "same_repository"

  defp in_force_when_asked(%Promotion{in_force_digest: nil}), do: nil

  defp in_force_when_asked(%Promotion{in_force_digest: digest, application: application}),
    do: Applications.get_version_by_digest(application, digest)

  # Whether an approval by the reader would be taken today, as `approved/4` decides it: the
  # button is offered only then.
  defp approvable(review) do
    checks = [
      review.there? and review.approve?,
      review.promotion.state == :requested,
      not (review.self and review.four_eyes),
      review.breaks == [] or review.breaks_held,
      not review.changed and review.refusals == [],
      review.requester_can_deploy == true and review.candidate_active,
      not review.register.needed or review.register.held
    ]

    Map.put(review, :approvable?, Enum.all?(checks))
  end

  @doc """
  Whether a promotion waits for a candidate of the application `application_id` in the
  environment `environment_id`: one that a later deployment there withdraws once it is active
  (D-105), which the deploy page says before a person confirms it.
  """
  @spec waiting_from?(Ecto.UUID.t(), Ecto.UUID.t()) :: boolean()
  def waiting_from?(application_id, environment_id) do
    Repo.exists?(
      from p in Promotion,
        join: d in assoc(p, :candidate),
        where:
          p.state == :requested and p.application_id == ^application_id and
            d.application_id == ^application_id and d.environment_id == ^environment_id
    )
  end

  @doc """
  The promotions waiting for an approval `scope` may give: requested, to a production environment
  where it holds `ehos.release.approve` for the application, oldest first. With four eyes, not
  those it asked for or whose candidate it deployed. One that puts another authority in force
  there, an application's first among them, only where it holds `ehos.application.register` too
  (D-52, D-119): it waits for someone who may give both.
  """
  @spec waiting(Scope.t() | nil) :: [Promotion.t()]
  def waiting(scope), do: waiting(scope, four_eyes?())

  # `waiting/1` under the four eyes `four_eyes?/0` answered on another process: a promotion's mail
  # (`Ehos.Promotions.WaitingMail`) works out whom to tell off the caller's process, where a test's
  # settings do not reach. Nothing a person calls passes it.
  @doc false
  @spec waiting(Scope.t() | nil, boolean()) :: [Promotion.t()]
  def waiting(%Scope{person: %Person{} = person}, four_eyes?) do
    case Authority.scopes(person, @approve) do
      [] ->
        []

      held ->
        query =
          from p in Promotion,
            join: d in assoc(p, :candidate),
            as: :candidate,
            where: p.state == :requested,
            where: ^Enum.reduce(held, false, &reached/2),
            order_by: [asc: p.inserted_at],
            preload: [:application, :environment, candidate: :environment]

        promotions = query |> without_own(person, four_eyes?) |> Repo.all()
        in_force = in_force_of(promotions)
        registers = Authority.scopes(person, @register)

        Enum.filter(
          promotions,
          &(may_put_in_force?(&1, in_force, registers) and breaks_held?(&1, held))
        )
    end
  end

  def waiting(_scope, _four_eyes?), do: []

  # D-52, D-119: approving a promotion that changes the authority in force there is also
  # registering it, as `approvable/1` decides for the review. What is in force, and where the
  # person registers, are each read once for the whole list.
  defp may_put_in_force?(promotion, in_force, registers) do
    current = in_force[{promotion.application_id, promotion.environment_id}]

    Applications.authority_change(current, promotion.authority_digest) == "unchanged" or
      Enum.any?(registers, &Authority.contains?(&1, at(promotion)))
  end

  # D-132: a break on purpose waits only for someone who may approve the promotions of every
  # application it broke when it was requested; its approval checks again under the lock.
  defp breaks_held?(%Promotion{breaks_readers: []}, _held), do: true

  defp breaks_held?(%Promotion{breaks_readers: ids, environment_id: environment_id}, held),
    do:
      Enum.all?(ids, fn id ->
        Enum.any?(held, &Authority.contains?(&1, {:application, id, environment_id}))
      end)

  defp in_force_of([]), do: %{}

  defp in_force_of(promotions) do
    pairs = promotions |> Enum.map(&{&1.application_id, &1.environment_id}) |> Enum.uniq()

    condition =
      Enum.reduce(pairs, false, fn {application_id, environment_id}, conditions ->
        dynamic(
          [f],
          ^conditions or
            (f.application_id == ^application_id and f.environment_id == ^environment_id)
        )
      end)

    Repo.all(
      from f in VersionInForce,
        join: v in assoc(f, :manifest_version),
        where: ^condition,
        select: {{f.application_id, f.environment_id}, v}
    )
    |> Map.new()
  end

  # Each scope the approval is held at, as a condition on a promotion.
  defp reached(:platform, _conditions), do: true

  defp reached({:application, id}, conditions),
    do: dynamic([p], ^conditions or p.application_id == ^id)

  defp reached({:application, id, environment_id}, conditions),
    do:
      dynamic(
        [p],
        ^conditions or (p.application_id == ^id and p.environment_id == ^environment_id)
      )

  defp without_own(query, person, true),
    do:
      from([p, candidate: d] in query,
        where: p.requested_by_id != ^person.id and d.deployed_by_id != ^person.id
      )

  defp without_own(query, _person, false), do: query

  defp reads?(scope, application) do
    principal = scope && scope.person

    Enum.any?([@deploy, @register, @approve], fn capability ->
      principal
      |> Authority.scopes(capability)
      |> Enum.any?(&within?(&1, application))
    end)
  end

  defp within?(:platform, _application), do: true
  defp within?({:application, id}, %Application{id: id}), do: true
  defp within?({:application, id, _environment_id}, %Application{id: id}), do: true
  defp within?(_scope, _application), do: false

  defp read_overview(scope, application, limit) do
    candidates =
      Repo.all(
        from d in Deployment,
          join: e in assoc(d, :environment),
          where:
            d.application_id == ^application.id and d.state == :active and
              e.type == :ephemeral and e.application_id == ^application.id and
              is_nil(e.removed_at),
          order_by: [desc: d.inserted_at],
          # D-146: and the build each was made from, without its manifest or stated commits.
          preload: [:manifest_version, environment: e, build: ^Builds.shown()]
      )

    promotions =
      Repo.all(
        from p in Promotion,
          where: p.application_id == ^application.id,
          order_by: [desc: p.inserted_at, desc: p.id],
          limit: ^limit,
          preload: [:environment, candidate: :environment]
      )

    waiting =
      Repo.all(
        from p in Promotion,
          where: p.application_id == ^application.id and p.state == :requested,
          preload: [:environment]
      )

    production =
      Repo.all(
        from e in Environment,
          where: e.type == :production and is_nil(e.removed_at),
          order_by: e.name
      )

    labels =
      candidates
      |> Enum.map(& &1.deployed_by_id)
      |> Enum.concat(Enum.flat_map(promotions, &[&1.requested_by_id, &1.decided_by_id]))
      |> Enum.concat(Enum.map(waiting, & &1.requested_by_id))
      |> Enum.reject(&is_nil/1)
      |> Accounts.principal_labels()

    %{
      candidates:
        for candidate <- candidates do
          %{
            deployment: candidate,
            environment: candidate.environment,
            by: label(labels, candidate.deployed_by_id),
            addresses: Deployments.addresses_of(candidate, application, candidate.environment)
          }
        end,
      production: production,
      promotions:
        for promotion <- promotions do
          %{
            promotion: promotion,
            requested_by: label(labels, promotion.requested_by_id),
            decided_by: label(labels, promotion.decided_by_id)
          }
        end,
      waiting: Enum.map(waiting, &waiting_one(application, &1, labels)),
      way: way(scope, application, production, candidates),
      four_eyes: four_eyes?()
    }
  end

  # #802: one step of the way per production environment, from the candidates the page reads,
  # and for each environment its newest promotion, the deployment active there and the promotion
  # that brought its version, read for someone who acts there.
  defp way(scope, application, production, candidates) do
    person = scope && scope.person
    latest = latest_promotions(application, production)
    starting = starting(application)

    Map.new(production, fn environment ->
      at = {:application, application.id, environment.id}
      known? = Enum.any?([@approve, @deploy, @register], &Authority.allowed?(person, &1, at))
      running = if known?, do: running(application, environment)
      brought = running && promotion_of(running)

      # What an attempt is newer than: the candidate behind the version production runs, which a
      # rotation there keeps, else that version; to someone who may not see it, the candidate of
      # the newest promotion, approved.
      since =
        cond do
          brought ->
            brought.candidate

          running ->
            running

          not known? and match?(%Promotion{state: :approved}, latest[environment.id]) ->
            latest[environment.id].candidate

          true ->
            nil
        end

      step =
        way_at(
          {latest[environment.id], known?},
          Enum.filter(candidates, &newer?(&1, since)),
          Enum.filter(starting, &newer?(&1, since)),
          brought != nil
        )

      {environment.id, %{at: step, in_production: brought != nil, known: known?}}
    end)
  end

  defp way_at({%Promotion{state: :requested}, _known?}, _candidates, _starting, _promoted?),
    do: :requested

  # Approved, to someone who may not see production's side, until a newer candidate is the next
  # attempt.
  defp way_at({%Promotion{state: :approved}, false}, [_ | _], _starting, _promoted?),
    do: :candidate

  defp way_at({%Promotion{state: :approved}, false}, [], _starting, _promoted?), do: :approved

  # Approved and starting there.
  defp way_at({%Promotion{state: :approved} = latest, true}, candidates, starting, promoted?) do
    if latest.deployment && latest.deployment.state in [:pending, :activating],
      do: :approved,
      else: way_at({nil, true}, candidates, starting, promoted?)
  end

  defp way_at(_over, [_ | _], _starting, _promoted?), do: :candidate
  defp way_at(_over, [], [_ | _], _promoted?), do: :deployed
  defp way_at(_over, [], [], true), do: :in_production
  defp way_at(_over, [], [], false), do: :none

  # Each production environment's newest promotion, with the deployment its approval made.
  defp latest_promotions(application, production) do
    ids = Enum.map(production, & &1.id)

    Repo.all(
      from p in Promotion,
        where: p.application_id == ^application.id and p.environment_id in ^ids,
        order_by: [asc: p.environment_id, desc: p.inserted_at, desc: p.id],
        distinct: p.environment_id,
        preload: [:deployment, :candidate]
    )
    |> Map.new(&{&1.environment_id, &1})
  end

  # #1015: production's deployment in force when it is asked for (D-65, `Deployment.in_force/0`,
  # written out for the partial index): one a promotion approved just before may be pending or
  # starting, its version in force already, while the one it replaces is still active; and where a
  # version activated by hand before D-154 is still in force, production runs that deployment.
  defp in_force_deployment_id(application, environment) do
    Repo.one(
      from d in Deployment,
        where:
          d.application_id == ^application.id and d.environment_id == ^environment.id and
            d.state in [:pending, :activating, :active],
        order_by: [desc: d.inserted_at, desc: d.id],
        limit: 1,
        select: d.id
    )
  end

  # What production runs: its newest deployment that is active. A rotation still starting has not
  # replaced it yet.
  defp running(application, environment) do
    Repo.one(
      from d in Deployment,
        where:
          d.application_id == ^application.id and d.environment_id == ^environment.id and
            d.state == :active,
        order_by: [desc: d.inserted_at, desc: d.id],
        limit: 1
    )
  end

  # The approved promotion there that brought what runs: of its image and manifest, which a
  # rotation keeps, whose own deployment ran, with its candidate.
  defp promotion_of(running) do
    Repo.one(
      from p in Promotion,
        join: brought in assoc(p, :deployment),
        where:
          p.application_id == ^running.application_id and
            p.environment_id == ^running.environment_id and p.state == :approved and
            p.image_digest == ^running.image_digest and
            p.manifest_digest == ^running.manifest_digest and
            brought.state not in [:failed, :withdrawn],
        order_by: [desc: p.inserted_at, desc: p.id],
        limit: 1,
        preload: :candidate
    )
  end

  # Deployments the application's live ephemeral environments are starting.
  defp starting(application) do
    environments =
      from e in Environment,
        where:
          e.type == :ephemeral and e.application_id == ^application.id and is_nil(e.removed_at),
        select: e.id

    Repo.all(
      from d in Deployment,
        where:
          d.environment_id in subquery(environments) and
            d.application_id == ^application.id and d.state in [:pending, :activating]
    )
  end

  # Decided after `since`, in EHOS's order (the moment, then the id), and of another image or
  # manifest.
  defp newer?(_deployment, nil), do: true

  defp newer?(deployment, since),
    do:
      {DateTime.to_unix(deployment.inserted_at, :microsecond), deployment.id} >
        {DateTime.to_unix(since.inserted_at, :microsecond), since.id} and
        (deployment.image_digest != since.image_digest or
           deployment.manifest_digest != since.manifest_digest)

  # #649: a waiting request, and whether the version in force has moved past it since, with
  # another promotion's deployment (D-154).
  defp waiting_one(application, promotion, labels) do
    in_force = Applications.version_in_force(application, promotion.environment)

    %{
      promotion: promotion,
      requested_by: label(labels, promotion.requested_by_id),
      stale: (in_force && in_force.digest) != promotion.in_force_digest
    }
  end

  defp label(_labels, nil), do: nil

  defp label(labels, id) do
    case labels do
      %{^id => %{label: label}} -> label
      _unknown -> nil
    end
  end

  defp application(name) do
    case Applications.get_application_by_name(name) do
      %Application{} = application -> {:ok, application}
      nil -> {:error, :not_found}
    end
  end

  defp environment(name) do
    case Environments.get_environment_by_name(name) do
      %Environment{} = environment -> {:ok, environment}
      nil -> {:error, :not_found}
    end
  end

  defp deployment_of(application, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %Deployment{} = deployment <-
           Repo.one(
             from d in Deployment,
               where: d.id == ^id and d.application_id == ^application.id,
               preload: [:environment, :manifest_version]
           ) do
      {:ok, deployment}
    else
      _none -> {:error, :not_found}
    end
  end

  # D-105: a candidate is active in an ephemeral environment of its own application, read again
  # under the application's lock.
  #
  # Under the lock, it is read to share, so a teardown or a supersession that would withdraw it
  # waits for the request, and then withdraws the promotion too.
  defp candidate(application, id, lock) do
    query =
      from d in Deployment,
        join: e in assoc(d, :environment),
        where:
          d.id == ^id and d.state == :active and e.type == :ephemeral and
            e.application_id == ^application.id and is_nil(e.removed_at),
        preload: [environment: e]

    query = if lock == :locked, do: from(d in query, lock: "FOR SHARE OF d0"), else: query

    case Repo.one(query) do
      %Deployment{} = candidate -> {:ok, candidate}
      nil -> {:error, :not_a_candidate}
    end
  end

  defp current(environment) do
    case Environments.lock_current(environment.id, :share) do
      %Environment{} = current -> {:ok, current}
      nil -> {:error, :not_found}
    end
  end

  defp production(%Environment{type: :production}), do: :ok
  defp production(%Environment{}), do: {:error, :not_production}

  defp promotion(id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %Promotion{} = promotion <-
           Repo.one(
             from p in Promotion,
               where: p.id == ^id,
               preload: [
                 :application,
                 :environment,
                 :manifest_version,
                 :in_force_deployment,
                 candidate: [:environment, build: :registered_by_person]
               ]
           ) do
      {:ok, promotion}
    else
      _none -> {:error, :not_found}
    end
  end

  # FM-26: what is decided is the candidate's manifest as it was kept, whose digest is the one the
  # promotion names.
  defp parsed(%ManifestVersion{canonical: canonical, digest: digest}) do
    {:ok, %{digest: ^digest} = parsed} = Manifest.parse(canonical)
    {:ok, parsed}
  end

  # FM-29: as a deployment, a production deployment that declares a secret is decided only while
  # OpenBao answers, asked before the transaction opens.
  defp secrets_available(
         scope,
         promotion,
         %{manifest: %{runtime: %EhosYaml{secrets: [_ | _]}}} = parsed
       ) do
    if Secrets.available?() do
      :ok
    else
      _ =
        Audit.refused(
          scope,
          "promotion.approve",
          :secrets_unavailable,
          entry(promotion, @approve, parsed)
        )

      {:error, :secrets_unavailable}
    end
  end

  defp secrets_available(_scope, _promotion, _parsed), do: :ok

  # D-105: an approver refuses with their reason, so the requester learns why.
  defp reason(reason) do
    case Promotion.reason_changeset(:reason, reason) do
      %{valid?: true} = changeset -> {:ok, Ecto.Changeset.get_field(changeset, :reason)}
      _invalid -> {:error, :invalid_reason}
    end
  end

  # D-47: taken first in each decision, before any role binding is read, so a binding being removed
  # is waited for and then seen; the approver's, the requester's and those an approval's deployment
  # reads alike (#553).
  defp bindings_held, do: Authority.lock_bindings(:shared)

  defp person(%Scope{person: %Person{}}), do: :ok
  defp person(_scope), do: {:error, :forbidden}

  defp allowed(scope, capability, at) do
    if Authority.allowed?(scope.person, capability, at),
      do: :ok,
      else: {:error, :forbidden, details: %{"needs" => capability}}
  end

  defp at(%Promotion{application_id: application_id, environment_id: environment_id}),
    do: {:application, application_id, environment_id}

  defp entry(promotion, capability) do
    [
      capability: capability,
      scope: at(promotion),
      details: %{"promotion_id" => promotion.id}
    ]
  end

  # D-135: an approval's record names the hosts outside the installation the candidate names.
  defp entry(promotion, capability, parsed) do
    Keyword.update!(
      entry(promotion, capability),
      :details,
      &Map.merge(&1, Deployments.egress_details(parsed))
    )
  end
end
