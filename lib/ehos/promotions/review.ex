defmodule Ehos.Promotions.Review do
  @moduledoc """
  What an approver reads before deciding a promotion (D-105), `review/3`: production's side, the
  readers it would break, GitHub's comparison and the commits between, and whether the reader may
  approve it today. `Ehos.Promotions` holds the API; `review/3` is documented there. It decides
  nothing; a refused read is recorded as `promotion.read`.
  """

  import Ehos.Promotions.Lookup,
    only: [
      assistant_moved?: 1,
      at: 1,
      ei_export_moved?: 1,
      parsed: 1,
      promotion: 1,
      reads?: 2,
      requester: 2,
      running: 2
    ]

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{EhosYaml, ManifestVersion}
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Builds.{Build, Source}
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Deployments.Promotion
  alias Ehos.EiExport
  alias Ehos.Installation
  alias Ehos.Mailer.Relay, as: MailRelay
  alias Ehos.Promotions
  alias Ehos.Promotions.{Callers, ReaderCheck, Readers}
  alias Ehos.Services.Agreements

  @deploy "ehos.application.deploy"
  @register "ehos.application.register"
  @approve "ehos.release.approve"

  @doc "`Ehos.Promotions.review/3`: what deciding the promotion would bind to."
  @spec review(Scope.t() | nil, term(), Ecto.UUID.t() | nil) ::
          {:ok, Promotions.review()} | {:error, :forbidden | :not_found}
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
      four_eyes: Promotions.four_eyes?(),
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
      mail_relay: [],
      callers: nil,
      services_hosts: [],
      service_callers: nil,
      assistants: nil,
      assistants_opened_earlier: [],
      assistants_changed: false,
      ei_export: nil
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

  # D-214: each capability whose exposure, confirmation or guidance it changes for an assistant
  # against production's document in force, what it opens that production hides, which needs the
  # right to register as a change of authority does, as its approval counts it (#2052), and whether
  # production's documents are no longer the ones its approval is bound to, as the approval decides
  # it (#2053, #2490), each document read once
  # (#2154). Once decided, nil, nothing and no: production's document is then its own.
  # #2246: of what it opens, what only an earlier deployment that may be in force again hides is
  # named apart, since the list of changes compares with the newest alone.
  defp assistants_side(promotion, environment, true = _requested?) do
    side = Deployments.assistant_review(promotion.candidate, environment.id)
    earlier = side.opened -- Applications.opened_in(side.changes)
    {side.changes, side.opened, earlier, assistant_moved?(promotion)}
  end

  defp assistants_side(_promotion, _environment, false = _requested?), do: {nil, [], [], false}

  # D-EI: what the candidate lets out to the `ei` role against production's export as the promotion
  # was asked for, which its approval is bound to, while it waits: the export on each side, `from`
  # nil with nothing in force; each value that starts or stops leaving, or changes; whether
  # production's export documents moved since; and whether a personal value starts to leave, or a
  # value leaves as it is where it was a pseudonym, also in what production let out before its export
  # stopped or by a deployment that failed, which widens authority (D-119). Nil once decided, and for a utility service, which
  # exports nothing.
  defp ei_export_side(
         %Promotion{application: %{kind: :application}} = promotion,
         true = _requested?
       ) do
    production = promotion.in_force_deployment
    candidate = promotion.candidate
    shown = production && production.ei_export_document_id

    let_out = List.delete(let_out(promotion), shown)

    documents =
      [shown, candidate.ei_export_document_id | let_out]
      |> Enum.reject(&is_nil/1)
      |> EiExport.documents()

    from = documents[shown]
    to = documents[candidate.ei_export_document_id]

    from
    |> EiExport.changes(to, Enum.map(let_out, &documents[&1]))
    |> Map.merge(%{
      from: production && EiExport.shown(production),
      to: EiExport.shown(candidate),
      changed: ei_export_moved?(promotion)
    })
  end

  defp ei_export_side(_promotion, _requested?), do: nil

  defp let_out(promotion) do
    pair = {promotion.application_id, promotion.environment_id}
    Map.get(Deployments.ei_exports_let_out([pair]), pair, [])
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
    {refusals, services_hosts} = waiting(promotion, readers, requested?)

    {assistants, opened, opened_earlier, assistants_moved?} =
      assistants_side(promotion, environment, requested?)

    ei_export = ei_export_side(promotion, requested?)

    diff = %{Applications.diff(from, to) | capabilities_opened: opened}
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
        needed: register_needed?(requested?, authority, opened, ei_export),
        held: Authority.allowed?(person, @register, at)
      },
      refusals: refusals,
      readers_said: readers.said,
      breaks: readers.breaks,
      breaks_held: readers.held,
      # Asked only of a promotion that waits: nil once it is decided.
      requester_can_deploy: requested? && match?({:ok, _}, requester(promotion, at)),
      callers: callers_side(scope, promotion, requested?),
      services_hosts: services_hosts,
      service_callers: service_callers(scope, promotion, requested?),
      assistants: assistants,
      assistants_opened_earlier: opened_earlier,
      assistants_changed: assistants_moved?,
      ei_export: ei_export
    }
  end

  # P-6, D-214, D-EI: another authority, a capability opened to an assistant, or a personal value
  # that starts to leave or leaves as it is where it was a pseudonym, while the promotion waits.
  defp register_needed?(false = _requested?, _authority, _opened, _ei_export), do: false

  defp register_needed?(true = _requested?, authority, opened, ei_export),
    do: authority == "changed" or opened != [] or match?(%{widens: true}, ei_export)

  # D-175 (#1645): what a promotion of a utility service puts in front of its callers there, while
  # it waits: each application that asks to call it or is agreed to, with its service agreement,
  # as the service's tab lists them, named as D-132 names readers; nil for an application, and
  # once it is decided, when the callers now no longer say what the decision was about.
  defp service_callers(_scope, _promotion, false = _requested?), do: nil

  defp service_callers(_scope, %Promotion{application: %{kind: :application}}, _requested?),
    do: nil

  defp service_callers(scope, %Promotion{application: service, environment: environment}, true) do
    requests = Agreements.requests_of(service, environment)
    seen = Readers.seen(scope, environment, Enum.map(requests, & &1.application_id))
    {open, hidden} = Enum.split_with(requests, &MapSet.member?(seen, &1.application_id))

    %{
      named:
        Enum.map(
          open,
          &%{
            application: &1.application,
            asks: &1.asks,
            deployed: &1.deployed,
            agreed: &1.agreement != nil,
            holds: &1.holds,
            application_side: &1.application_side
          }
        ),
      others: if(hidden == [], do: nil, else: Readers.hidden())
    }
  end

  # While it waits: why production would refuse it, and the hosts the candidate reaches through each
  # utility service it starts to ask for there (D-175). A decided promotion's manifest is not
  # parsed again. One that EHOS no longer reads is refused for its reasons, and the page still
  # offers to refuse or withdraw it.
  defp waiting(_promotion, _readers, false = _requested?), do: {[], []}

  defp waiting(%Promotion{} = promotion, readers, true),
    do: waiting_for(promotion, parsed(promotion.manifest_version), readers)

  defp waiting_for(%Promotion{} = promotion, {:ok, parsed}, readers) do
    %Promotion{application: application, environment: environment} = promotion
    asked = Enum.map(parsed.manifest.runtime.services, & &1.name)

    {Deployments.refusals(environment, application, parsed) ++ readers.refused,
     Agreements.hosts_started(environment, application, asked)}
  end

  defp waiting_for(_promotion, {:error, {:would_be_refused, reasons}}, readers),
    do: {reasons ++ readers.refused, []}

  # D-175: the callers a promotion of a utility service that adds a host decides for. While it
  # waits, as its approval would read them now; once decided, as its request kept them.
  defp callers_side(scope, %Promotion{environment: environment} = promotion, requested?) do
    outcome =
      if requested?,
        do: Callers.check(environment, promotion.application, promotion.manifest_version),
        else: %{
          adds: promotion.adds_hosts,
          before: [],
          after: [],
          callers:
            promotion.callers
            |> Applications.get_applications()
            |> Enum.map(&%{id: &1.id, name: &1.name})
            |> Enum.sort_by(& &1.name)
        }

    if outcome.adds == [] do
      nil
    else
      %{
        adds: outcome.adds,
        named: Callers.named(scope, environment, outcome),
        held: Readers.approves_each?(scope, environment, Callers.ids(outcome)),
        changed:
          requested? and Callers.unkept(outcome, promotion.adds_hosts, promotion.callers) != []
      }
    end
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
        compared(in_force, promotion)
    end
  end

  defp compared(in_force, promotion) do
    case Source.compare(in_force.source, promotion.candidate.source) do
      {:ok, url} ->
        {%{url: url, missing: []}, changes(in_force.source, promotion.candidate)}

      {:error, missing} ->
        {%{url: nil, missing: Enum.map(missing, &missing/1)}, nil}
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
      is_nil(review.callers) or (review.callers.held and not review.callers.changed),
      as_asked?(review) and review.refusals == [],
      Installation.image_allowed(review.promotion.image) == :ok,
      review.requester_can_deploy == true and review.candidate_active,
      not review.register.needed or review.register.held
    ]

    Map.put(review, :approvable?, Enum.all?(checks))
  end

  # Production's version, assistant document and export document are those it was asked for
  # against, which its approval is bound to.
  defp as_asked?(review),
    do:
      not review.changed and not review.assistants_changed and
        not (review.ei_export != nil and review.ei_export.changed)
end
