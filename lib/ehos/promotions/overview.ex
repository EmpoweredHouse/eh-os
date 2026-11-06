defmodule Ehos.Promotions.Overview do
  @moduledoc """
  What an application's promotions page, the API and the deploy page read of its promotions: the
  candidates and the promotions with the way to each production environment (`overview/3`), the
  promotions waiting for a person's approval (`waiting/1`), and whether one waits for a candidate
  of an environment (`waiting_from?/2`). `Ehos.Promotions` holds the API; each function here is
  documented there. None of it decides; a refused read is recorded as `promotion.read`.
  """

  import Ecto.Query, only: [from: 2, dynamic: 2]
  import Ehos.Promotions.Lookup, only: [application: 1, at: 1, reads?: 2, running: 2]

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Applications.VersionInForce
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Builds
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.Environment
  alias Ehos.Promotions.{FourEyes, Promotion}
  alias Ehos.Repo

  @deploy "ehos.application.deploy"
  @register "ehos.application.register"
  @approve "ehos.release.approve"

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

  @doc "`Ehos.Promotions.history_limit/0`: the most promotions `overview/3` lists."
  @spec history_limit() :: pos_integer()
  def history_limit, do: @history_limit

  @doc "`Ehos.Promotions.overview/3`: the application's candidates and promotions."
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
  def waiting(scope), do: waiting(scope, FourEyes.four_eyes?())

  @doc "`Ehos.Promotions.waiting/2`: `waiting/1` under four eyes answered on another process."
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
      four_eyes: FourEyes.four_eyes?()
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
end
