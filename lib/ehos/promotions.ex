defmodule Ehos.Promotions do
  @moduledoc """
  Requests, approves, refuses and withdraws the promotion of a candidate to a production
  environment (D-105).

  A **candidate** is a deployment `active` in an ephemeral environment of its application.
  A **promotion** takes one candidate to one production environment, and is a record of its own,
  `requested → approved | refused | withdrawn` (`Ehos.Deployments.Promotion`):

  - `request/4`, by a person who holds `ehos.application.deploy` for the application in that
    production environment. Refused when the candidate is not one, the environment is not a
    production one, or production's decision would be refused today, but for the authority it
    needs (`Ehos.Deployments.refusals/3`), or when it would stop publishing a name another
    application there subscribes to (D-132, `Ehos.Promotions.ReaderCheck`). With `break:` a
    reason, it breaks those readers on purpose: it is made, keeps the reason and the applications
    it breaks, and waits only for someone who may approve their promotions too. It keeps the
    candidate's image and digests, and the version in force in production. One request waits per
    application there:
    - the same person asking again for the same candidate, with production as it was, gets the
      request already waiting, and nothing new is made;
    - a request someone else made, still approvable against the version in force, is replaced only
      when `replace:` names it, and is otherwise refused as `{:already_requested, id}`, naming the
      one waiting, so nobody withdraws a request they were not shown;
    - any other waiting request (the person's own, or one the version in force has moved past) is
      withdrawn by the new one.
  - `approve/2`, by a person who holds `ehos.release.approve` there, and `ehos.application.register`
    as well when the manifest's authority is not the one in force (P-6), when the candidate
    opens to an assistant a capability that the deployment in force there hides (D-214), or when
    its export document starts to let out a personal value, or lets one out as it is that
    production's, as the review showed it, lets out as a pseudonym (D-EI, D-119). With four
    eyes on, neither the candidate's deployer nor the requester may approve (`:self_approval`).
    The approval decides production's deployment, the decision `Ehos.Deployments.deploy/5` makes,
    for the requester, who is its deployer and must still hold `ehos.application.deploy` there,
    from the same image and manifest (FM-26), against production's names, bindings and secrets
    (FM-23).
    Under that decision's lock, the readers there are checked (FM-27): a promotion that would
    stop publishing a name another application there subscribes to is refused as
    `:would_be_refused`, unless it was asked for as a break on purpose and the approver holds
    `ehos.release.approve` there for each application it breaks (`:readers_not_held` otherwise).
    A promotion of a utility service that adds a host outside, or a port of one, to its version in
    force there is a decision of its callers too (D-175, `Ehos.Promotions.Callers`): the request
    keeps the hosts it adds and the applications with a service agreement there; the approval,
    under the same lock, is refused as `:callers_changed` when it finds a host or a caller the
    request did not keep, and as `:callers_not_held` unless the approver holds
    `ehos.release.approve` there for each caller. One that passes agrees for each caller's side.
    When that decision is refused, the approval is, and the promotion stays requested.
  - `refuse/3`, by a holder of `ehos.release.approve` there, with a reason.
  - `withdraw/2`, by its requester or a holder of `ehos.application.deploy` there. A candidate that
    stops being active withdraws its promotion (`withdraw_with_candidates/2`).

  Every decision, refused as well as allowed, is in the audit record, as `promotion.*`.

  This module holds the API and the decisions. The reads are `Ehos.Promotions.Review` and
  `Ehos.Promotions.Overview`, the four eyes setting is the installation's (`four_eyes?/0`), and
  what both sides look up is `Ehos.Promotions.Lookup`. Callers outside call this module only.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Builds,
      Ehos.Deployments,
      Ehos.EiExport,
      Ehos.Environments,
      Ehos.Installation,
      Ehos.Landscape,
      Ehos.Mail,
      Ehos.Mailer,
      Ehos.Principals,
      Ehos.Repo,
      Ehos.Secrets,
      Ehos.Services,
      Ehos.Text
    ]

  import Ecto.Query, only: [from: 2]

  import Ehos.Promotions.Lookup,
    only: [
      application: 1,
      assistant_moved?: 1,
      assistant_shown: 1,
      at: 1,
      ei_export_moved?: 1,
      ei_export_shown: 1,
      parsed: 1,
      promotion: 1,
      requester: 2
    ]

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Applications.EhosYaml
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Deployments.Promotion
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Installation
  alias Ehos.Promotions.{Callers, Overview, ReaderCheck, Readers, Review, WaitingMail}
  alias Ehos.Repo
  alias Ehos.Secrets
  alias Ehos.Services.Agreements

  @deploy "ehos.application.deploy"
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
          | :callers_changed
          | :callers_not_held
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
    callers_changed:
      "since the promotion was requested, the utility service has a caller or a host to add that " <>
        "the request did not name; ask for the promotion again",
    callers_not_held:
      "the promotion adds a host that the utility service's callers reach through it, and only " <>
        "someone who holds ehos.release.approve there for each of them may approve it",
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
  Whether four eyes holds on promotions: the installation's setting
  (`Ehos.Installation.four_eyes?/0`, D-105, D-128).
  """
  @spec four_eyes?() :: boolean()
  defdelegate four_eyes?, to: Installation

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
         {:ok, candidate} <- deployment_of(application, candidate_id) do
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

      requested_once_checked(
        scope,
        entry,
        checked,
        {application, environment, candidate, at},
        %{replace: replace, break: break}
      )
    end
  end

  # The manifest is parsed once the caller may ask: its reasons, when EHOS no longer reads it, are
  # production's refusals.
  defp requested_once_checked(scope, entry, checked, it, asked) do
    {application, environment, candidate, at} = it

    with :ok <- checked(scope, "promotion.request", entry, checked),
         {:ok, parsed} <- read_manifest(scope, "promotion.request", entry, candidate),
         do:
           refused_or_decided(
             scope,
             entry,
             {application, environment, candidate, parsed, at},
             asked
           )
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
         # D-237: a prefix removed since the candidate was deployed, before anyone approves it;
         # its approval checks again (Ehos.Deployments.decide_promoted/8).
         do: Installation.image_allowed(candidate.image)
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
        already_requested(scope, entry, it, asked, again?)

      # Production changed between the two checks; when it changed back, the record has the reasons.
      {:error, :would_be_refused} ->
        still_refused(scope, it, asked)

      decided ->
        decided
    end
  end

  defp already_requested(
         scope,
         entry,
         {application, environment, _candidate, _parsed, _at} = it,
         asked,
         again?
       ) do
    case {waiting_there(application, environment), again?} do
      {[waiting | _], _again?} -> {:error, {:already_requested, waiting.id}}
      {[], false} -> decide_request(scope, entry, it, asked, true)
      {[], true} -> {:error, {:already_requested, nil}}
    end
  end

  defp still_refused(scope, {application, environment, candidate, parsed, _at}, asked) do
    readers = ReaderCheck.check(environment.id, application, candidate)

    case refusals(scope, environment, application, parsed, readers, asked.break) do
      [] -> {:error, :would_be_refused}
      refusals -> {:error, {:would_be_refused, refusals}}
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

  # The kept manifest, parsed; one EHOS no longer reads is refused for its reasons, and recorded.
  defp read_manifest(scope, action, entry, %{manifest_version: version}) do
    with {:error, {:would_be_refused, reasons}} = refused <- parsed(version) do
      details = &Map.put(&1, "refusals", reasons)

      _ =
        Audit.refused(scope, action, :would_be_refused, Keyword.update!(entry, :details, details))

      refused
    end
  end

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
         # request or is seen by it (D-58), then the application's. #2258: with the decision's locks
         # before it, so the production it reads below, which decides the waiting promotion still
         # as asked, does not move before it commits.
         {:ok, environment} <- Deployments.lock_as_deciding(environment, application.name),
         _application = Applications.lock_application(application.id),
         {:ok, candidate} <- candidate(application, candidate.id, :locked),
         readers = ReaderCheck.check(environment.id, application, candidate),
         :ok <- would_be_allowed(scope, environment, application, parsed, readers, asked.break) do
      # D-175: the hosts a utility service's promotion adds and its callers there, kept as they
      # are now, under the application's row, which every service agreement for it takes.
      version = Repo.preload(candidate, :manifest_version).manifest_version
      callers = Callers.check(environment, application, version)
      asked = asked |> Map.put(:readers, readers) |> Map.put(:callers, callers)
      same_or_replacing(scope, {application, environment, candidate}, asked)
    end
  end

  defp same_or_replacing(scope, {application, environment, candidate}, asked) do
    in_force = Applications.version_in_force(application, environment)
    waiting = waiting_there(application, environment)

    production = in_force && in_force.digest

    case Enum.find(
           waiting,
           &(again?(&1, scope, candidate, production) and
               same_break?(&1, asked) and same_callers?(&1, asked))
         ) do
      %Promotion{} = same ->
        {:ok, {:waiting, same}, details: %{"promotion_id" => same.id, "already_waiting" => true}}

      nil ->
        replacing(
          scope,
          {application, environment, candidate},
          waiting,
          {in_force, production},
          asked
        )
    end
  end

  # #649: someone else's request that could still be approved is withdrawn only when asked to.
  defp replacing(scope, it, waiting, {in_force, production}, asked) do
    others = Enum.filter(waiting, &others?(&1, scope, production))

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
            p.state == :requested,
        preload: :in_force_deployment
    )
  end

  # The same person asking again for the same candidate, with production as it was.
  defp again?(promotion, scope, candidate, production) do
    promotion.requested_by_id == scope.person.id and promotion.candidate_id == candidate.id and
      as_asked?(promotion, production)
  end

  # Someone else's request that could still be approved, as far as production goes.
  defp others?(promotion, scope, production) do
    promotion.requested_by_id != scope.person.id and as_asked?(promotion, production)
  end

  # Production as the promotion was asked for against: its version in force, its assistant
  # documents (D-214, #2466) and its export documents (D-EI), which its approval is bound to.
  defp as_asked?(promotion, in_force_digest),
    do:
      promotion.in_force_digest == in_force_digest and not assistant_moved?(promotion) and
        not ei_export_moved?(promotion)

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
        breaks_readers: if(asked.break, do: Readers.broken_readers(asked.readers), else: []),
        adds_hosts: asked.callers.adds,
        callers: Callers.ids(asked.callers)
      })

    {:ok, {:made, promotion},
     details: %{
       "promotion_id" => promotion.id,
       "candidate_environment" => candidate.environment.name,
       "in_force" => promotion.in_force_digest,
       "withdrew" => withdrew,
       "readers" => Readers.recorded(scope, environment, asked.readers),
       "callers" => Callers.recorded(scope, environment, asked.callers)
     }}
  end

  # D-175: a request is the one waiting only when it keeps the same hosts and callers, so a caller
  # given a service agreement since is kept by a new request, which its approval can then pass.
  defp same_callers?(promotion, %{callers: callers}),
    do: promotion.adds_hosts == callers.adds and promotion.callers == Callers.ids(callers)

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
         {:ok, parsed} <-
           read_manifest(scope, "promotion.approve", entry(promotion, @approve), promotion),
         :ok <- secrets_available(scope, promotion, parsed) do
      decided =
        Audit.decide(scope, "promotion.approve", entry(promotion, @approve, parsed), fn ->
          approved(scope, promotion, parsed, at)
        end)

      approval_outcome(scope, promotion, decided)
    end
  end

  defp approval_outcome(scope, promotion, decided) do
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
             shown(promotion),
             candidate,
             &others_hold(scope, promotion, candidate, &1)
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

  # What the promotion's review showed of production, which its approval is bound to: the version
  # in force when it was asked for, its assistant document (D-214) and its export document (D-EI).
  defp shown(promotion),
    do: [
      in_force: promotion.in_force_digest,
      assistant_in_force: assistant_shown(promotion),
      ei_export_in_force: ei_export_shown(promotion),
      in_force_deployment: promotion.in_force_deployment_id
    ]

  # Run by the deployment's decision under the environment's lock and the application's row, so it
  # sees every deployment decided there before it, and every service agreement for a utility
  # service: what the promotion does to the applications that read it (D-132), and to those that
  # call it (D-175).
  defp others_hold(scope, promotion, candidate, environment) do
    with {:ok, readers} <- readers_hold(scope, promotion, candidate, environment),
         {:ok, callers} <- callers_hold(scope, promotion, environment),
         do: {:ok, Map.merge(readers, callers)}
  end

  # D-175: the hosts the promotion adds and the callers there, read again; the approver decides for
  # each caller's side, and an approval that passes is that side's agreement to the added hosts.
  defp callers_hold(scope, promotion, environment) do
    outcome = Callers.check(environment, promotion.application, promotion.manifest_version)
    recorded = Callers.recorded(scope, environment, outcome)
    ids = Callers.ids(outcome)

    cond do
      outcome.adds == [] and outcome.before == outcome.after ->
        {:ok, %{}}

      outcome.adds == [] ->
        :ok =
          Agreements.narrowed_by_promotion(
            promotion.application_id,
            environment.id,
            outcome.before,
            outcome.after
          )

        {:ok, %{}}

      Callers.unkept(outcome, promotion.adds_hosts, promotion.callers) != [] ->
        {:error, :callers_changed, details: %{"callers" => recorded}}

      not Readers.approves_each?(scope, environment, ids) ->
        {:error, :callers_not_held, details: %{"callers" => recorded}}

      true ->
        agreed =
          Agreements.agreed_by_promotion(scope, promotion.application_id, environment.id, %{
            before: outcome.before,
            adds: outcome.adds,
            after: outcome.after,
            callers: ids
          })

        # The record names only the callers the approver may see, as it does the others.
        seen = Enum.filter(agreed, &(&1 in recorded["applications"]))
        {:ok, %{"callers" => Map.put(recorded, "agreed", seen)}}
    end
  end

  # D-132: a break on purpose is approved only by someone who may approve the promotions of every
  # application it breaks.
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

  @doc "`Ehos.Deployments.withdraw_with_candidates/2`, which the record's context holds."
  @spec withdraw_with_candidates([Ecto.UUID.t()], Scope.t() | nil) :: [Promotion.t()]
  defdelegate withdraw_with_candidates(candidate_ids, scope \\ Scope.governance()),
    to: Deployments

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

  To someone who acts there, `running` is the deployment active there, with its build,
  `running_by` the label of who deployed it, and
  `starting` the approved promotion whose deployment there is still pending or activating, with
  its candidate (D-235); to anyone else both are nil.
  """
  @type way :: %{
          at: :none | :deployed | :candidate | :requested | :approved | :in_production,
          in_production: boolean(),
          known: boolean(),
          running: Deployment.t() | nil,
          running_by: String.t() | nil,
          starting: Promotion.t() | nil
        }

  @doc "The most promotions `overview/3` lists."
  @spec history_limit() :: pos_integer()
  defdelegate history_limit, to: Overview

  @doc """
  The application `name`'s candidates and promotions, for someone who holds
  `ehos.application.deploy`, `ehos.application.register` or `ehos.release.approve` anywhere in it.
  A refusal is recorded as `promotion.read`; an allowed read is not.
  """
  @spec overview(Scope.t() | nil, String.t(), keyword()) ::
          {:ok, overview()} | {:error, :forbidden | :not_found}
  defdelegate overview(scope, name, opts \\ []), to: Overview

  @doc """
  Whether a promotion waits for a candidate of the application `application_id` in the
  environment `environment_id`: one that a later deployment there withdraws once it is active
  (D-105), which the deploy page says before a person confirms it.
  """
  @spec waiting_from?(Ecto.UUID.t(), Ecto.UUID.t()) :: boolean()
  defdelegate waiting_from?(application_id, environment_id), to: Overview

  @doc """
  The promotions waiting for an approval `scope` may give: requested, to a production environment
  where it holds `ehos.release.approve` for the application, oldest first. With four eyes, not
  those it asked for or whose candidate it deployed. One that puts another authority in force
  there, an application's first among them, only where it holds `ehos.application.register` too
  (D-52, D-119): it waits for someone who may give both.
  """
  @spec waiting(Scope.t() | nil) :: [Promotion.t()]
  defdelegate waiting(scope), to: Overview

  # `waiting/1` under the four eyes `four_eyes?/0` answered on another process: a promotion's mail
  # (`Ehos.Promotions.WaitingMail`) works out whom to tell off the caller's process, where a test's
  # settings do not reach. Nothing a person calls passes it.
  @doc false
  @spec waiting(Scope.t() | nil, boolean()) :: [Promotion.t()]
  defdelegate waiting(scope, four_eyes?), to: Overview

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
    installation's mail relay, as `Ehos.Mailer.Relay` finds them while it waits for a decision
    (D-141); empty to someone who does not act there and once it is decided;
  - `callers`, for a promotion of a utility service that adds a host there (D-175): the hosts it
    adds (`adds`), its callers there named as D-132 names readers (`named`), whether the reader
    holds `ehos.release.approve` there for each (`held`), and whether a host or a caller is not
    among those the request kept (`changed`), which refuses the approval; nil otherwise;
  - `services_hosts`, the hosts outside that the candidate reaches through each utility service it
    starts to ask for there, as `Ehos.Services.Agreements.hosts_started/3` says, while it waits;
  - `service_callers`, for a promotion of a utility service that waits (D-175): the applications
    that ask to call it there or are agreed to, each with its service agreement as the service's
    tab lists it (`named`), those the reader may see as D-132 names readers, and, once, "an application
    you may not open" where there are others (`others`), else nil; nil for an application, once
    it is decided, and to someone who does not act there;
  - `assistants`, while it waits, each capability whose exposure to an AI assistant, confirmation
    or guidance differs from the assistant document in force there, with both sides, each saying
    whether the contract or its domain opened it (`Ehos.Applications.assistant_changes/2`, D-214);
    nil once it is decided, and to someone who does not act there; and `assistants_changed`,
    whether that document is no longer the one at the request, which refuses the approval.
    What it opens that production hides, in `diff`'s `capabilities_opened`, counts too what an
    earlier deployment there hides that is in force again if the newer ones fail; and
    `assistants_opened_earlier`, of those, the ones `assistants` does not show opened, which only
    such an earlier deployment hides (#2246), `[]` once it is decided;
  - `ei_export`, while an application's promotion waits, what its candidate lets out to the `ei`
    role against production's export as it was asked for (D-EI): `from` and `to`, the export on
    each side as `Ehos.EiExport.shown/1` gives it, `from` nil with nothing in force there;
    `description`, whether the description of the application's business leaves on each side;
    `views`, each value that starts or stops leaving or changes, and `widens`, whether one widens
    authority, so that approving also needs `ehos.application.register` (D-119), as
    `Ehos.EiExport.changes/2` gives them; and `changed`, whether production's export documents
    moved since, which refuses the approval.
    Nil once it is decided, for a utility service, and to someone who does not act there.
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
  defdelegate review(scope, id, application_id \\ nil), to: Review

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

  defp production(%Environment{type: :production}), do: :ok
  defp production(%Environment{}), do: {:error, :not_production}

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

  defp entry(promotion, capability) do
    [
      capability: capability,
      scope: at(promotion),
      details: %{"promotion_id" => promotion.id}
    ]
  end

  # D-135, D-41: an approval's record names the hosts outside the installation the candidate
  # names, and the events it publishes and subscribes to.
  defp entry(promotion, capability, parsed) do
    Keyword.update!(
      entry(promotion, capability),
      :details,
      &(&1
        |> Map.merge(Deployments.egress_details(parsed))
        |> Map.merge(Deployments.events_details(parsed)))
    )
  end
end
