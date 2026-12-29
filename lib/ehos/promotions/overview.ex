defmodule Ehos.Promotions.Overview do
  @moduledoc """
  What an application's promotions page, the API and the deploy page read of its promotions: the
  candidates and the promotions with the way to each production environment (`overview/3`), the
  promotions waiting for a person's approval (`waiting/1`), and whether one waits for a candidate
  of an environment (`waiting_from?/2`). `Ehos.Promotions` holds the API; each function here is
  documented there. None of it decides; a refused read is recorded as `promotion.read`.
  """

  import Ecto.Query, only: [from: 2, dynamic: 2]

  import Ehos.Promotions.Lookup,
    only: [application: 1, assistant_moved?: 1, at: 1, ei_export_shown: 1, reads?: 2, running: 2]

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Applications.VersionInForce
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Builds
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Deployments.Promotion
  alias Ehos.EiExport
  alias Ehos.Environments.Environment
  alias Ehos.Principals
  alias Ehos.Promotions
  alias Ehos.Repo

  @deploy "ehos.application.deploy"
  @register "ehos.application.register"
  @approve "ehos.release.approve"

  @history_limit 50

  @doc "`Ehos.Promotions.history_limit/0`: the most promotions `overview/3` lists."
  @spec history_limit() :: pos_integer()
  def history_limit, do: @history_limit

  @doc "`Ehos.Promotions.overview/3`: the application's candidates and promotions."
  @spec overview(Scope.t() | nil, String.t(), keyword()) ::
          {:ok, Promotions.overview()} | {:error, :forbidden | :not_found}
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

  @doc "`Ehos.Promotions.waiting_from?/2`: whether a promotion waits for a candidate there."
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

  @doc "`Ehos.Promotions.waiting/1`: the promotions waiting for an approval `scope` may give."
  @spec waiting(Scope.t() | nil) :: [Promotion.t()]
  def waiting(scope), do: waiting(scope, Promotions.four_eyes?())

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
            preload: [:application, :environment, :in_force_deployment, candidate: :environment]

        promotions = query |> without_own(person, four_eyes?) |> Repo.all()
        registers = Authority.scopes(person, @register)

        in_force = %{
          versions: in_force_of(promotions),
          assistants:
            promotions
            |> Enum.map(&{&1.application_id, &1.environment_id})
            |> Deployments.assistant_documents_may_be_in_force(),
          exports:
            promotions
            |> Enum.reject(&registers?(&1, registers))
            |> exports()
        }

        Enum.filter(
          promotions,
          &(may_put_in_force?(&1, in_force, registers) and breaks_held?(&1, held))
        )
    end
  end

  def waiting(_scope, _four_eyes?), do: []

  # D-52, D-119: approving a promotion that changes the authority in force there, opens to an
  # assistant what production's deployment in force hides (D-214), or widens what leaves to
  # recipients (D-EI), is also registering it, as `approvable/1` decides for the review. The
  # versions in force, the ids of the assistant documents there, the export documents, and where
  # the person registers, are each read once for the whole list; an assistant document is read
  # only for a promotion the person may not register whose candidate's document is another than
  # one there (#2049), and an export document likewise.
  defp may_put_in_force?(promotion, in_force, registers) do
    current = in_force.versions[{promotion.application_id, promotion.environment_id}]

    registers?(promotion, registers) or
      (Applications.authority_change(current, promotion.authority_digest) == "unchanged" and
         Deployments.assistant_opened(
           promotion.candidate,
           promotion.environment_id,
           in_force.assistants
         ) == [] and export_narrow?(promotion, in_force.exports))
  end

  defp registers?(promotion, registers),
    do: Enum.any?(registers, &Authority.contains?(&1, at(promotion)))

  # D-EI: the export documents of production at the request and of the candidate, where the
  # candidate brings another one, and what production let out last where it had none, read once for
  # the whole list.
  defp exports(promotions) do
    let_out =
      for(
        %Promotion{candidate: %{ei_export_document_id: to}} = promotion when is_binary(to) <-
          promotions,
        ei_export_shown(promotion) == nil,
        do: pair(promotion)
      )
      |> Deployments.ei_exports_let_out()

    documents =
      promotions
      |> Enum.flat_map(&compared_exports/1)
      |> Enum.concat(let_out |> Map.values() |> List.flatten())
      |> Enum.uniq()
      |> EiExport.documents()

    %{documents: documents, let_out: let_out}
  end

  defp compared_exports(%Promotion{candidate: %{ei_export_document_id: to}} = promotion)
       when is_binary(to) do
    case ei_export_shown(promotion) do
      ^to -> []
      nil -> [to]
      from -> [from, to]
    end
  end

  defp compared_exports(_promotion), do: []

  defp pair(promotion), do: {promotion.application_id, promotion.environment_id}

  # Whether the candidate lets out to recipients nothing that widens authority, against what
  # production let out at the request, as the approval checks it (`EiExport.personal_started/3`).
  defp export_narrow?(%Promotion{candidate: %{ei_export_document_id: to}} = promotion, exports)
       when is_binary(to) do
    from = ei_export_shown(promotion)
    let_out = exports.let_out |> Map.get(pair(promotion), []) |> Enum.map(&exports.documents[&1])

    from == to or
      EiExport.personal_started(exports.documents[from], exports.documents[to], let_out) == []
  end

  defp export_narrow?(_promotion, _exports), do: true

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
          preload: [:environment, :in_force_deployment]
      )

    production =
      Repo.all(
        from e in Environment,
          where: e.type == :production and is_nil(e.removed_at),
          order_by: e.name
      )

    way = way(scope, application, production, candidates)

    labels = labels(candidates, way, promotions, waiting)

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
      way: Map.new(way, fn {id, step} -> {id, running_by(step, labels)} end),
      four_eyes: Promotions.four_eyes?()
    }
  end

  # #802: one step of the way per production environment, from the candidates the page reads,
  # and for each environment its newest promotion, the deployment active there and the promotion
  # that brought its version, read for someone who acts there.
  defp way(scope, application, production, candidates) do
    person = scope && scope.person
    latest = latest_promotions(application, production)
    starting = starting(application)

    production
    |> Map.new(fn environment ->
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

      {environment.id,
       Map.merge(
         %{at: step, in_production: brought != nil, known: known?},
         production_side(known?, running, latest[environment.id])
       )}
    end)
    |> with_builds()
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

  # D-235: what runs there, and the approved promotion starting there, told only to someone who
  # acts there.
  defp production_side(false = _known?, _running, _latest),
    do: %{running: nil, running_by: nil, starting: nil}

  defp production_side(true = _known?, running, latest),
    do: %{running: running, running_by: nil, starting: starting_there(latest)}

  # D-235: the build of each version production's side names, read once for every environment.
  defp with_builds(way) do
    steps = Map.values(way)
    running = shown_builds(for %{running: %Deployment{} = running} <- steps, do: running)

    candidates =
      shown_builds(for %{starting: %Promotion{candidate: candidate}} <- steps, do: candidate)

    Map.new(way, fn {id, step} ->
      {id,
       %{
         step
         | running: step.running && running[step.running.id],
           starting:
             step.starting && %{step.starting | candidate: candidates[step.starting.candidate.id]}
       }}
    end)
  end

  # Who each candidate, promotion and request names, and who deployed what production runs (D-235),
  # read at once.
  defp labels(candidates, way, promotions, waiting) do
    candidates
    |> Enum.map(& &1.deployed_by_id)
    |> Enum.concat(for %{running: %Deployment{deployed_by_id: id}} <- Map.values(way), do: id)
    |> Enum.concat(Enum.flat_map(promotions, &[&1.requested_by_id, &1.decided_by_id]))
    |> Enum.concat(Enum.map(waiting, & &1.requested_by_id))
    |> Enum.reject(&is_nil/1)
    |> Principals.labels()
  end

  defp running_by(%{running: %Deployment{deployed_by_id: id}} = step, labels),
    do: %{step | running_by: label(labels, id)}

  defp running_by(step, _labels), do: step

  defp shown_builds(deployments),
    do: deployments |> Repo.preload(build: Builds.shown()) |> Map.new(&{&1.id, &1})

  # D-235: an approved promotion whose deployment there is still starting, with its candidate.
  defp starting_there(
         %Promotion{state: :approved, deployment: %Deployment{state: state}} = latest
       )
       when state in [:pending, :activating],
       do: latest

  defp starting_there(_latest), do: nil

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
  # another promotion's deployment (D-154), or the assistant documents its approval is bound to
  # (D-214, #2490): as the approval decides it.
  defp waiting_one(application, promotion, labels) do
    in_force = Applications.version_in_force(application, promotion.environment)

    %{
      promotion: promotion,
      requested_by: label(labels, promotion.requested_by_id),
      stale:
        (in_force && in_force.digest) != promotion.in_force_digest or
          assistant_moved?(promotion)
    }
  end

  defp label(_labels, nil), do: nil

  defp label(labels, id) do
    case labels do
      %{^id => %{label: label}} -> label
      _unknown -> nil
    end
  end
end
