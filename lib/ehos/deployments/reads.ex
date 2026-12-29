defmodule Ehos.Deployments.Reads do
  @moduledoc false

  # The read side of Ehos.Deployments: the environments, landscapes and deployments a scope may
  # see, and an application's history in an environment. Its callers name Ehos.Deployments.

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{Application, ManifestVersion, VersionInForce}
  alias Ehos.Audit
  alias Ehos.Audit.Event
  alias Ehos.Authority
  alias Ehos.Builds
  alias Ehos.Deployments.{Addresses, Deployment, Refusal}
  alias Ehos.DomainFeed.Activation
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Principals
  alias Ehos.Repo
  alias Ehos.Secrets

  import Ecto.Query, only: [from: 2, dynamic: 1, dynamic: 2]

  @deploy "ehos.application.deploy"
  @register "ehos.application.register"

  # Literal in the queries, so that the partial indexes on these states serve every plan of them.
  @in_force Deployment.in_force()

  # How many deployments, and how many refusals, an application's page shows in an environment.
  @history_limit 50

  # #2365: how long a failed deployment stays on Home when no later one succeeds there.
  @failed_days 7

  @doc "The database's clock: the one that writes a deployment's and an audit event's time."
  @spec database_now() :: DateTime.t()
  def database_now do
    %{rows: [[at]]} = Repo.query!("SELECT timezone('UTC', statement_timestamp())")
    DateTime.from_naive!(at, "Etc/UTC")
  end

  @spec visible_environments(Scope.t() | nil, Application.t()) :: [Environment.t()]
  def visible_environments(scope, %Application{id: id}) do
    held = held(scope)

    for environment <- Environments.list_environments(),
        visible?(held, environment, id),
        do: environment
  end

  @spec visible_applications(Scope.t() | nil | {:held, [Authority.scope()]}, Environment.t(), [
          Ecto.UUID.t()
        ]) :: [Ecto.UUID.t()]
  def visible_applications({:held, held}, %Environment{} = environment, application_ids),
    do: Enum.filter(application_ids, &visible?(held, environment, &1))

  def visible_applications(scope, environment, application_ids),
    do: visible_applications({:held, held(scope)}, environment, application_ids)

  @spec landscape_environment(Scope.t() | nil, String.t()) ::
          {:ok, Environment.t(), [Authority.scope()]} | {:error, :not_found | :forbidden}
  def landscape_environment(scope, name) when is_binary(name) do
    given = %{"environment" => Audit.given(name)}
    held = held(scope)

    with %Environment{} = environment <- Environments.visible_named(scope, name),
         true <- Enum.any?(held, &reads_in?(&1, environment)) do
      {:ok, environment, held}
    else
      _none -> unknown(scope, held, nil, given)
    end
  end

  @spec events_in_force(Scope.t() | nil, String.t()) ::
          {:ok, Environment.t(), [Applications.events_in_force()]}
          | {:error, :not_found | :forbidden}
  def events_in_force(scope, name) when is_binary(name) do
    # Whom the reader may see first, so only their versions are read and decoded.
    with {:ok, environment, held} <- landscape_environment(scope, name) do
      in_force = Applications.applications_in_force(environment.id)
      visible = visible_applications({:held, held}, environment, in_force)
      {:ok, environment, Applications.events_in_force(environment.id, visible)}
    end
  end

  @spec graph_deployment(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, Deployment.t(), Deployment.t() | nil} | {:error, :not_found}
  def graph_deployment(scope, name, id) when is_binary(name) and is_binary(id) do
    held = held(scope)

    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Deployment{} = deployment <-
           Repo.one(
             from d in Deployment,
               join: a in assoc(d, :application),
               join: e in subquery(Environments.current()),
               on: e.id == d.environment_id,
               where: d.id == ^uuid and a.name == ^name,
               preload: [:application, :environment]
           ) do
      if visible?(held, deployment.environment, deployment.application_id) do
        {:ok, deployment, later_active(deployment)}
      else
        given = %{"application" => Audit.given(name), "deployment" => Audit.given(id)}
        _ = refuse_read(scope, given, scope: {:application, deployment.application_id})
        {:error, :not_found}
      end
    else
      _none -> {:error, :not_found}
    end
  end

  # The application's latest `active` deployment in the environment, as the landscape draws it,
  # when it is another than `deployment` and decided after it.
  defp later_active(%Deployment{} = deployment) do
    Repo.one(
      from d in Deployment,
        where:
          d.application_id == ^deployment.application_id and
            d.environment_id == ^deployment.environment_id and d.state == :active and
            d.id != ^deployment.id and d.inserted_at > ^deployment.inserted_at,
        order_by: [desc: d.inserted_at, desc: d.id],
        limit: 1
    )
  end

  @spec reads_landscape?(Scope.t() | nil, Environment.t()) :: boolean()
  def reads_landscape?(scope, %Environment{} = environment),
    do: Enum.any?(held(scope), &reads_in?(&1, environment))

  @spec landscape_environments(Scope.t() | nil) :: [Environment.t()]
  def landscape_environments(scope), do: readable_landscapes(held(scope))

  @spec listed_landscapes(Scope.t() | nil) :: {:ok, [Environment.t()]} | {:error, :forbidden}
  def listed_landscapes(scope) do
    case held(scope) do
      [] ->
        _ = refuse_read(scope, %{}, [])
        {:error, :forbidden}

      held ->
        {:ok, readable_landscapes(held)}
    end
  end

  defp readable_landscapes(held) do
    for environment <- Environments.list_environments(),
        Enum.any?(held, &reads_in?(&1, environment)),
        do: environment
  end

  # Whether a scope holds some application there: the whole platform, an application whose
  # environment it may be, or one there.
  defp reads_in?(:platform, _environment), do: true

  defp reads_in?({:application, id}, environment),
    do: Environments.of_application?(environment, id)

  defp reads_in?(
         {:application, id, environment_id},
         %Environment{id: environment_id} = environment
       ),
       do: Environments.of_application?(environment, id)

  defp reads_in?(_scope, _environment), do: false

  defp visible?(held, environment, id),
    do:
      Environments.of_application?(environment, id) and
        Enum.any?(held, &Authority.contains?(&1, {:application, id, environment.id}))

  defp held(scope),
    do: Enum.flat_map([@deploy, @register], &Authority.scopes(Scope.principal(scope), &1))

  @spec failed_lately(Scope.t() | nil, [Ecto.UUID.t()]) :: [Deployment.t()]
  def failed_lately(_scope, []), do: []

  def failed_lately(scope, application_ids) do
    case held(scope) do
      [] ->
        []

      held ->
        query =
          from d in Deployment,
            join: s in subquery(latest_settled(application_ids)),
            on: s.id == d.id,
            join: e in assoc(d, :environment),
            where: s.state == :failed and d.updated_at > ago(@failed_days, "day"),
            order_by: [desc: d.updated_at, desc: d.id],
            preload: [:application, environment: e]

        # D-98: a utility service's copy in another application's preview is none of the
        # service's environments, as the history the row leads to says.
        query
        |> Repo.all()
        |> Enum.filter(&visible?(held, &1.environment, &1.application_id))
    end
  end

  # The latest deployment of each application in each environment not removed that succeeded,
  # failed or was withdrawn (a utility service's copy, D-188): one still pending or activating, or
  # superseded before it was written, does not hide the failure before it. Only those decided in
  # the window, and a day before it for an activation that failed late, are read, so Home does not
  # read every deployment ever made.
  defp latest_settled(application_ids) do
    from d in Deployment,
      join: e in subquery(Environments.current()),
      on: e.id == d.environment_id,
      where:
        d.application_id in ^application_ids and d.state in [:active, :failed, :withdrawn] and
          d.inserted_at > ago(@failed_days + 1, "day"),
      distinct: [d.application_id, d.environment_id],
      order_by: [d.application_id, d.environment_id, desc: d.inserted_at, desc: d.id],
      select: %{id: d.id, state: d.state}
  end

  @spec history(Scope.t() | nil, Application.t(), Environment.t(), [{:limit, pos_integer()}]) ::
          {:ok, Ehos.Deployments.history()} | {:error, :forbidden}
  def history(scope, %Application{} = application, %Environment{} = environment, opts \\ []) do
    limit = Keyword.get(opts, :limit, @history_limit)

    if reads_history?(scope, application, environment) do
      # #802: the names of the secrets a deployment changed, to someone who may list them.
      names? = Secrets.listable?(scope, application, environment)
      {:ok, read_history(application, environment, limit, names?)}
    else
      {:error, :forbidden}
    end
  end

  @spec reads_history?(Scope.t() | nil, Application.t(), Environment.t()) :: boolean()
  def reads_history?(scope, %Application{id: application_id}, %Environment{id: environment_id}),
    do: reads_history?(scope, {:application, application_id, environment_id})

  # D-110: a deployment identity reads only where it may deploy, its application's ephemeral
  # environments, as Ehos.Authority decides, not wherever the person it acts for may.
  defp reads_history?(%Scope{deployment_identity: %{}} = scope, at),
    do: Authority.allowed?(Scope.principal(scope), @deploy, at)

  defp reads_history?(scope, at), do: Enum.any?(held(scope), &Authority.contains?(&1, at))

  @spec history_limit() :: pos_integer()
  def history_limit, do: @history_limit

  @spec history_named(Scope.t() | nil, String.t(), String.t(), [{:limit, pos_integer()}]) ::
          {:ok, Ehos.Deployments.history()} | {:error, :forbidden | :not_found}
  def history_named(scope, name, environment_name, opts \\ [])
      when is_binary(name) and is_binary(environment_name) do
    given = %{"application" => Audit.given(name), "environment" => Audit.given(environment_name)}

    application = Applications.get_application_by_name(name)

    # D-98, #654: another application's ephemeral environment is none of this one's.
    with %Application{} <- application,
         %Environment{} = environment <- Environments.visible_named(scope, environment_name),
         true <- Environments.of_application?(environment, application.id) do
      history_or_refused(scope, application, environment, opts, given)
    else
      _none -> unknown(scope, application, given)
    end
  end

  defp history_or_refused(scope, application, environment, opts, given) do
    with {:error, :forbidden} = refused <- history(scope, application, environment, opts) do
      _ = refuse_read(scope, given, scope: {:application, application.id, environment.id})
      refused
    end
  end

  # A name that is none: told to someone who could read whatever it named, and otherwise refused,
  # for the application when it is one, or with the names alone.
  # D-110: to a pipeline, any environment not its own is none.
  defp unknown(scope, application, given), do: unknown(scope, held(scope), application, given)

  defp unknown(%Scope{deployment_identity: %{}}, _held, _application, _given),
    do: {:error, :not_found}

  defp unknown(scope, held, application, given) do
    {at, entry} =
      if application,
        do: {{:application, application.id}, [scope: {:application, application.id}]},
        else: {:platform, []}

    if Enum.any?(held, &Authority.contains?(&1, at)) do
      {:error, :not_found}
    else
      _ = refuse_read(scope, given, entry)
      {:error, :forbidden}
    end
  end

  # As `manifest.read` is: only a refused read is recorded, with what the caller gave.
  defp refuse_read(scope, given, entry),
    do:
      Audit.refused(
        scope,
        "deployment.read",
        :missing_capability,
        Keyword.merge([capability: @deploy, details: given], entry)
      )

  defp read_history(application, environment, limit, names?) do
    ours = from d in Deployment, where: d.application_id == ^application.id

    ours =
      from d in ours,
        where: d.environment_id == ^environment.id,
        order_by: [desc: d.inserted_at, desc: d.id]

    in_force =
      Repo.one(
        from d in ours,
          where: d.state in @in_force,
          limit: 1,
          # D-146: and the build it was made from, without its manifest or stated commits.
          preload: [:manifest_version, :promotion, build: ^Builds.shown()]
      )

    deployments =
      Repo.all(
        from d in ours,
          where: d.id != ^((in_force && in_force.id) || Ecto.UUID.generate()),
          limit: ^limit,
          preload: [:promotion, build: ^Builds.shown()]
      )

    nexts = nexts([in_force | deployments], names?)
    in_force = in_force && promoted(in_force, environment)

    refused = refused(application, environment, limit)

    labels =
      [in_force | deployments]
      |> Enum.reject(&is_nil/1)
      |> Enum.map(& &1.deployed_by_id)
      |> Enum.concat(for event <- refused, event.actor_id, do: event.actor_id)
      |> Principals.labels()

    about = %{"application" => application.name, "environment" => environment.name}

    before =
      Enum.map(deployments, &Map.put(listed(&1, labels), :next, nexts[&1.id])) ++
        Enum.map(refused, &listed_refusal(&1, labels, about))

    %{
      in_force: in_force && listed(in_force, labels),
      addresses: Addresses.addresses(in_force, application, environment),
      # Both times come from the database's clock; an id settles the same microsecond.
      before: Enum.sort_by(before, &{DateTime.to_unix(&1.at, :microsecond), listed_id(&1)}, :desc)
    }
  end

  defp listed_id(%{deployment: %Deployment{id: id}}), do: id
  defp listed_id(%{id: id}), do: id

  # #802: each deployment read, by id, to the one after it among those read, in EHOS's order: by
  # the moment each was decided, then by id. One superseded names the first after it that did not
  # fail and was not withdrawn, which took its place; any other, the one decided next. The newest
  # read has none.
  defp nexts(deployments, names?) do
    sorted =
      deployments
      |> Enum.reject(&is_nil/1)
      |> Enum.sort_by(&{DateTime.to_unix(&1.inserted_at, :microsecond), &1.id})

    sorted
    |> Enum.with_index()
    |> Enum.flat_map(fn {older, index} ->
      later = Enum.drop(sorted, index + 1)

      case next_of(older, later) do
        nil ->
          []

        newer ->
          [
            {older.id,
             %{
               id: newer.id,
               at: newer.inserted_at,
               state: newer.state,
               changes: changes(older, newer, names?)
             }}
          ]
      end
    end)
    |> Map.new()
  end

  defp next_of(%Deployment{state: :superseded}, later),
    do: Enum.find(later, &(&1.state not in [:failed, :withdrawn])) || List.first(later)

  defp next_of(_older, later), do: List.first(later)

  # D-105, #802: a rotation of production's secrets keeps the promoted image and manifest, and no
  # promotion names the deployment it made: the approved promotion of that version whose own
  # deployment ran brought it, not one approved again whose deployment failed.
  defp promoted(%Deployment{promotion: nil} = deployment, %Environment{type: :production}) do
    promotion =
      Repo.one(
        from p in Ehos.Deployments.Promotion,
          join: brought in assoc(p, :deployment),
          where:
            p.application_id == ^deployment.application_id and
              p.environment_id == ^deployment.environment_id and p.state == :approved and
              p.image_digest == ^deployment.image_digest and
              p.manifest_digest == ^deployment.manifest_digest and
              brought.state not in [:failed, :withdrawn],
          order_by: [desc: p.inserted_at, desc: p.id],
          limit: 1
      )

    %{deployment | promotion: promotion}
  end

  defp promoted(deployment, _environment), do: deployment

  # The secrets by name to someone who may list them (`Secrets.listable?/3`); to anyone else, that
  # secrets changed and not which.
  defp changes(older, newer, names?) do
    secrets =
      case changed_secrets(older.spec, newer.spec) do
        [] -> false
        names when names? -> {:secrets, names}
        _names -> {:secrets, []}
      end

    Enum.reject(
      [
        older.image_digest != newer.image_digest && :image,
        older.manifest_digest != newer.manifest_digest && :manifest,
        secrets
      ],
      &(&1 == false)
    )
  end

  # D-99: a secret's version, or where it is read from, as the deployment was given it; one given
  # to only one of the two changed too.
  defp changed_secrets(older, newer) do
    {before, now} = {given_secrets(older), given_secrets(newer)}

    (Map.keys(before) ++ Map.keys(now))
    |> Enum.uniq()
    |> Enum.filter(&(before[&1] != now[&1]))
    |> Enum.sort()
  end

  defp given_secrets(%{"secrets" => secrets}) when is_list(secrets),
    do: Map.new(secrets, &{&1["name"], Map.take(&1, ~w(path version versionId))})

  defp given_secrets(_spec), do: %{}

  # D-39: what the decision refused once it knew the application. An environment of the same name
  # removed before this one was created is not this one.
  defp refused(application, environment, limit) do
    Repo.all(
      from e in Event,
        where:
          e.action == "deployment.deploy" and e.outcome == :refused and
            fragment("(?->>'application')", e.details) == ^application.name and
            fragment("(?->>'environment')", e.details) == ^environment.name and
            e.occurred_at >= ^environment.inserted_at,
        order_by: [desc: e.occurred_at, desc: e.id],
        limit: ^limit
    )
  end

  defp listed(deployment, labels),
    do: %{
      kind: :deployment,
      at: deployment.inserted_at,
      deployment: deployment,
      by: label(labels, deployment.deployed_by_id)
    }

  defp listed_refusal(event, labels, about) do
    %{
      kind: :refused,
      at: event.occurred_at,
      id: event.id,
      image: text(event.details["image"]),
      digest: text(event.details["digest"]),
      by: label(labels, event.actor_id),
      why: Refusal.sentence(event.reason, event.details, about)
    }
  end

  defp text(value) when is_binary(value), do: value
  defp text(_value), do: nil

  defp label(labels, id) do
    case Map.fetch(labels, id) do
      {:ok, %{label: label}} -> label
      :error -> nil
    end
  end

  @spec deployed(Scope.t() | nil, Environment.t()) :: [
          %{application: Application.t(), deployment: Deployment.t()}
        ]
  def deployed(scope, %Environment{id: environment_id}) do
    case held(scope) do
      [] ->
        []

      held ->
        Repo.all(
          from d in Deployment,
            join: a in assoc(d, :application),
            where: d.environment_id == ^environment_id and d.state in @in_force,
            distinct: d.application_id,
            order_by: [asc: d.application_id, desc: d.inserted_at, desc: d.id],
            preload: [application: a]
        )
        |> Enum.filter(fn deployment ->
          Enum.any?(
            held,
            &Authority.contains?(&1, {:application, deployment.application_id, environment_id})
          )
        end)
        |> Enum.map(&%{application: &1.application, deployment: &1})
        |> Enum.sort_by(& &1.application.name)
    end
  end

  @spec in_force_by_environment(Ecto.UUID.t()) :: %{Ecto.UUID.t() => Deployment.t()}
  def in_force_by_environment(application_id) do
    Repo.all(from d in in_force_query(application_id), distinct: d.environment_id)
    |> Map.new(&{&1.environment_id, &1})
  end

  # Whether a deployment of the application decided more than `pending_after` milliseconds ago may
  # be in force there. The database's clock wrote `inserted_at`, so it also says how long ago: the
  # node's clock may differ from it. `statement_timestamp()` reads that clock once for the query,
  # so the index can serve the comparison, as `clock_timestamp()` could not.
  @spec in_force_for?(Ecto.UUID.t(), Ecto.UUID.t(), non_neg_integer()) :: boolean()
  def in_force_for?(application_id, environment_id, pending_after) do
    Repo.exists?(
      from d in Deployment,
        where:
          d.application_id == ^application_id and d.environment_id == ^environment_id and
            d.state in @in_force and
            d.inserted_at <
              fragment(
                "timezone('UTC', statement_timestamp()) - make_interval(secs => ?::float8 / 1000)",
                ^pending_after
              )
    )
  end

  @spec first_by_version(Ecto.UUID.t()) :: %{Ecto.UUID.t() => Deployment.t()}
  def first_by_version(application_id) do
    Repo.all(
      from d in Deployment,
        where: d.application_id == ^application_id,
        distinct: d.manifest_version_id,
        order_by: [asc: d.inserted_at, asc: d.id],
        select:
          struct(d, [:id, :manifest_version_id, :environment_id, :deployed_by_id, :inserted_at])
    )
    |> Map.new(&{&1.manifest_version_id, &1})
  end

  @spec get_deployments([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => Deployment.t()}
  def get_deployments(ids) do
    Repo.all(from d in Deployment, where: d.id in ^ids, preload: :promotion)
    |> Map.new(&{&1.id, &1})
  end

  # D-155: the public entries of each application's deployment in force in each production
  # environment not removed, the newest in force deciding, as `in_force_by_environment/1`'s; or of
  # one application, or of one application in one environment.
  @spec public_entries_in_production(
          :all
          | {:application, Ecto.UUID.t()}
          | {Ecto.UUID.t(), Ecto.UUID.t()}
        ) :: [
          %{application: Application.t(), environment: Environment.t(), entries: [String.t()]}
        ]
  def public_entries_in_production(which) do
    from(d in Deployment,
      join: a in assoc(d, :application),
      join: e in assoc(d, :environment),
      where: d.state in @in_force and e.type == :production and is_nil(e.removed_at),
      distinct: [d.application_id, d.environment_id],
      order_by: [d.application_id, d.environment_id, desc: d.inserted_at, desc: d.id],
      select: {a, e, d.spec}
    )
    |> only(which)
    |> Repo.all()
    |> Enum.map(fn {application, environment, spec} ->
      %{application: application, environment: environment, entries: public_entries(spec)}
    end)
    |> Enum.reject(&(&1.entries == []))
    |> Enum.sort_by(&{&1.application.name, &1.environment.name})
  end

  @spec in_force_in_production() :: [Ehos.Deployments.in_force_in_production()]
  def in_force_in_production do
    in_force_in_production_query()
    |> Repo.all()
    |> Enum.sort_by(&{&1.application, &1.environment})
  end

  @spec in_force_in_production(String.t(), String.t()) ::
          Ehos.Deployments.in_force_in_production() | nil
  def in_force_in_production(application, environment)
      when is_binary(application) and is_binary(environment) do
    Repo.one(
      from [d, a, e] in in_force_in_production_query(),
        where: a.name == ^application and e.name == ^environment
    )
  end

  # D-EI: applications alone; a utility service exports nothing (D-175).
  defp in_force_in_production_query do
    from d in Deployment,
      join: a in assoc(d, :application),
      join: e in assoc(d, :environment),
      where:
        d.state in @in_force and e.type == :production and is_nil(e.removed_at) and
          a.kind == :application,
      distinct: [d.application_id, d.environment_id],
      order_by: [d.application_id, d.environment_id, desc: d.inserted_at, desc: d.id],
      select: %{
        application: a.name,
        application_id: a.id,
        environment: e.name,
        environment_id: e.id,
        deployment: d.id,
        image: d.image,
        ei_export_document_id: d.ei_export_document_id,
        ei_export_refusal: d.ei_export_refusal
      }
  end

  defp only(query, :all), do: query

  defp only(query, {:application, application_id}),
    do: from([d] in query, where: d.application_id == ^application_id)

  defp only(query, {application_id, environment_id}),
    do:
      from([d] in query,
        where: d.application_id == ^application_id and d.environment_id == ^environment_id
      )

  @spec public_entries(map()) :: [String.t()]
  def public_entries(%{"serves" => serves}) when is_list(serves),
    do: for(%{"name" => name, "public" => true} <- serves, do: name)

  def public_entries(_spec), do: []

  # D-155: in each of the environments, the applications whose deployment in force there names
  # another in its `signIn`, so they are given its canonical address (D-68): by environment and
  # name named, sorted. One query for them all.
  @spec naming_in_sign_in([Ecto.UUID.t()]) :: %{{Ecto.UUID.t(), String.t()} => [String.t()]}
  def naming_in_sign_in([]), do: %{}

  def naming_in_sign_in(environment_ids) do
    # The newest deployment in force of each application decides, as in public_entries_in_production/1.
    Repo.all(
      from d in Deployment,
        join: a in assoc(d, :application),
        where: d.environment_id in ^Enum.uniq(environment_ids) and d.state in @in_force,
        distinct: [d.application_id, d.environment_id],
        order_by: [d.application_id, d.environment_id, desc: d.inserted_at, desc: d.id],
        select: {d.environment_id, a.name, d.spec["signIn"]["applications"]}
    )
    |> Enum.flat_map(fn {environment_id, naming, named} ->
      for name <- List.wrap(named), is_binary(name), do: {{environment_id, name}, naming}
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {key, naming} -> {key, naming |> Enum.uniq() |> Enum.sort()} end)
  end

  # D-214: the assistant document the deployment in force there carried, by id.
  @spec assistant_document_id_in_force(Ecto.UUID.t(), Ecto.UUID.t()) :: Ecto.UUID.t() | nil
  def assistant_document_id_in_force(application_id, environment_id) do
    Repo.one(
      from d in in_force_query(application_id),
        where: d.environment_id == ^environment_id,
        limit: 1,
        select: d.assistant_document_id
    )
  end

  # D-214 (#2466): the deployment in force there and the assistant document it carried, by id, as
  # one read; nil when none is in force.
  @spec assistant_in_force(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {Ecto.UUID.t(), Ecto.UUID.t() | nil} | nil
  def assistant_in_force(application_id, environment_id) do
    Repo.one(
      from d in in_force_query(application_id),
        where: d.environment_id == ^environment_id,
        limit: 1,
        select: {d.id, d.assistant_document_id}
    )
  end

  # D-EI: the export document the deployment in force there carried, by id.
  @spec ei_export_document_id_in_force(Ecto.UUID.t(), Ecto.UUID.t()) :: Ecto.UUID.t() | nil
  def ei_export_document_id_in_force(application_id, environment_id) do
    Repo.one(
      from d in in_force_query(application_id),
        where: d.environment_id == ^environment_id,
        limit: 1,
        select: d.ei_export_document_id
    )
  end

  # D-EI: the export documents, by id, of the deployments there that may be in force and were
  # decided after the deployment `deployment_id`, as `assistant_documents_since/3`.
  @spec ei_export_documents_since(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t() | nil) ::
          [Ecto.UUID.t() | nil]
  def ei_export_documents_since(application_id, environment_id, deployment_id) do
    from(d in Deployment,
      where:
        d.application_id == ^application_id and d.environment_id == ^environment_id and
          d.state in @in_force,
      distinct: true,
      select: d.ei_export_document_id
    )
    |> decided_after(deployment_id)
    |> Repo.all()
  end

  # D-EI: `Ehos.Deployments.ei_exports_let_out/1`. A deployment's state does not say whether it was
  # ever active, so its activation does. One statement reads both tables, so that an activation
  # between two reads leaves no document out, and by their indexes. Measured with 100,000
  # deployments, 1,000 in each pair: 1 pair takes 1 ms and 100 take 42 ms, or 5 and 221 ms where
  # the last one that brought a document is the oldest.
  @spec ei_exports_let_out([{Ecto.UUID.t(), Ecto.UUID.t()}]) ::
          %{{Ecto.UUID.t(), Ecto.UUID.t()} => [Ecto.UUID.t()]}
  def ei_exports_let_out([]), do: %{}

  def ei_exports_let_out(pairs) do
    pairs =
      for {application_id, environment_id} <- Enum.uniq(pairs),
          do: %{application_id: application_id, environment_id: environment_id}

    last_active =
      from a in Activation,
        join: d in Deployment,
        on: d.id == a.deployment_id,
        where:
          a.application_id == parent_as(:pair).application_id and
            a.environment_id == parent_as(:pair).environment_id and
            not is_nil(d.ei_export_document_id),
        order_by: [desc: a.id],
        limit: 1,
        select: %{id: d.id, inserted_at: d.inserted_at}

    Repo.all(
      from p in values(pairs, %{application_id: Ecto.UUID, environment_id: Ecto.UUID}),
        as: :pair,
        left_lateral_join: last in subquery(last_active),
        on: true,
        join: d in Deployment,
        on: d.application_id == p.application_id and d.environment_id == p.environment_id,
        where: not is_nil(d.ei_export_document_id),
        where:
          is_nil(last.id) or d.inserted_at > last.inserted_at or
            (d.inserted_at == last.inserted_at and d.id >= last.id),
        distinct: true,
        select: {{p.application_id, p.environment_id}, d.ei_export_document_id}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # D-214 (#2466): the assistant documents, by id, of the deployments there that may be in force
  # and were decided after the deployment `deployment_id`, or all of them for nil. A deployment is
  # in force from its decision on, so one that may be in force now and was decided after another is
  # one that the other's reader did not see. Nil is a deployment that carried none.
  @spec assistant_documents_since(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t() | nil) ::
          [Ecto.UUID.t() | nil]
  def assistant_documents_since(application_id, environment_id, deployment_id) do
    from(d in Deployment,
      where:
        d.application_id == ^application_id and d.environment_id == ^environment_id and
          d.state in @in_force,
      distinct: true,
      select: d.assistant_document_id
    )
    |> decided_after(deployment_id)
    |> Repo.all()
  end

  defp decided_after(query, nil), do: query

  defp decided_after(query, deployment_id) do
    from d in query,
      join: s in Deployment,
      on: s.id == ^deployment_id,
      where: d.inserted_at > s.inserted_at or (d.inserted_at == s.inserted_at and d.id > s.id)
  end

  # D-214 (#2052): for each application and environment of `pairs`, the assistant documents, by id,
  # of its deployments there that may be in force: the newest, and each before it that is in force
  # again when the ones after it fail. Nil is a deployment that carried none; a pair with no
  # deployment that may be in force is left out. One query for them all.
  @spec assistant_document_ids_may_be_in_force([{Ecto.UUID.t(), Ecto.UUID.t()}]) ::
          %{{Ecto.UUID.t(), Ecto.UUID.t()} => [Ecto.UUID.t() | nil]}
  def assistant_document_ids_may_be_in_force([]), do: %{}

  def assistant_document_ids_may_be_in_force(pairs) do
    pairs = Enum.uniq(pairs)
    application_ids = pairs |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    environment_ids = pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
    wanted = MapSet.new(pairs)

    Repo.all(
      from d in Deployment,
        where:
          d.application_id in ^application_ids and d.environment_id in ^environment_ids and
            d.state in @in_force,
        distinct: true,
        select: {{d.application_id, d.environment_id}, d.assistant_document_id}
    )
    |> Enum.filter(&MapSet.member?(wanted, elem(&1, 0)))
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # Deployments.assistants_in_force/2's one statement: each application's version in force there,
  # and the document of its deployment in force, the newest of those that may be (D-65), which
  # DISTINCT ON keeps. One statement reads one snapshot, so no lock is taken to pair them.
  @spec assistants_in_force([Ecto.UUID.t()], Ecto.UUID.t()) ::
          [{Ecto.UUID.t(), ManifestVersion.t(), Ecto.UUID.t() | nil}]
  def assistants_in_force(application_ids, environment_id) do
    deployed =
      from d in Deployment,
        where:
          d.application_id in ^application_ids and d.environment_id == ^environment_id and
            d.state in @in_force,
        distinct: d.application_id,
        order_by: [d.application_id, desc: d.inserted_at, desc: d.id],
        select: %{application_id: d.application_id, document_id: d.assistant_document_id}

    Repo.all(
      from f in VersionInForce,
        join: v in assoc(f, :manifest_version),
        left_join: d in subquery(deployed),
        on: d.application_id == f.application_id,
        where: f.application_id in ^application_ids and f.environment_id == ^environment_id,
        select: {f.application_id, v, d.document_id}
    )
  end

  # An application's deployments that may be in force, newest first: the first of them in an
  # environment is the one in force there (D-65).
  @spec in_force_query(Ecto.UUID.t()) :: Ecto.Query.t()
  def in_force_query(application_id) do
    from d in Deployment,
      where: d.application_id == ^application_id and d.state in @in_force,
      order_by: [desc: d.inserted_at, desc: d.id]
  end

  @spec facts(Scope.t() | nil, [Ecto.UUID.t()]) ::
          %{Ecto.UUID.t() => Ehos.Deployments.facts() | nil}
  def facts(_scope, []), do: %{}

  def facts(scope, application_ids) do
    held = held(scope)
    readable = Enum.filter(application_ids, &readable?(held, &1))
    visible = fn application_id, environment -> visible?(held, environment, application_id) end

    in_production =
      readable
      |> in_force_in_production()
      |> Enum.filter(fn {id, environment, _image} -> visible.(id, environment) end)
      |> Enum.group_by(&elem(&1, 0), fn {_id, environment, image} ->
        %{environment: environment.name, image: image}
      end)

    ephemeral = Environments.ephemeral_of(readable)

    previews =
      ephemeral
      |> Enum.filter(&visible.(&1.application_id, &1))
      |> Enum.frequencies_by(& &1.application_id)

    # Only a scope bound in one environment needs to know whether it is production: one read, by
    # primary key, of the environments the reader is bound in, none when there are none.
    production_ids =
      Environments.production_ids(Enum.uniq(for {:application, _, e} <- held, do: e))

    ephemeral_ids = Enum.group_by(ephemeral, & &1.application_id, & &1.id)
    last_deployed = last_deployed(held, readable)
    readable = MapSet.new(readable)

    Map.new(application_ids, fn id ->
      facts =
        if MapSet.member?(readable, id),
          do: %{
            in_production: reached(held, id, production_ids, Map.get(in_production, id, [])),
            previews: reached(held, id, Map.get(ephemeral_ids, id, []), Map.get(previews, id, 0)),
            last_deployed_at: Map.get(last_deployed, id)
          }

      {id, facts}
    end)
  end

  # #2501: `fact` when `held` reaches any of the application's environments `environment_ids`, the
  # kind the fact describes; nil when it reaches none, so the reader learns nothing of them, not
  # that there is nothing there.
  defp reached(held, application_id, environment_ids, fact) do
    reaches? =
      Enum.any?(held, fn
        :platform -> true
        {:application, ^application_id} -> true
        {:application, ^application_id, e} -> e in environment_ids
        _other -> false
      end)

    if reaches?, do: fact
  end

  # Whether `held` reaches any environment of the application: a reader who may read none of its
  # deployments learns nothing of them, not that there are none.
  defp readable?(held, application_id),
    do: Enum.any?(held, &Applications.within_application?(&1, application_id))

  # The image in force of each application in each production environment not removed. Joined in
  # one statement with the environments, as `latest_settled/1` is: the read is one row per
  # application and production environment, and `visible?/3` needs the environment.
  defp in_force_in_production(application_ids) do
    Repo.all(
      from d in Deployment,
        join: e in subquery(Environments.current()),
        on: e.id == d.environment_id,
        where:
          d.application_id in ^application_ids and e.type == :production and
            d.state in @in_force,
        distinct: [d.application_id, d.environment_id],
        order_by: [d.application_id, d.environment_id, desc: d.inserted_at, desc: d.id],
        select: {d.application_id, e, d.image}
    )
  end

  # When each application was last deployed where `held` may read its deployments, a removed
  # environment too. The rule of `visible?/3` is in the statement, so that it answers one row per
  # application, whatever the number of environments and deployments behind it; the index on
  # `(application_id, environment_id, inserted_at)` serves it.
  defp last_deployed(_held, []), do: %{}

  defp last_deployed(held, application_ids) do
    Repo.all(
      from d in Deployment,
        join: e in assoc(d, :environment),
        where:
          d.application_id in ^application_ids and
            (is_nil(e.application_id) or e.application_id == d.application_id),
        where: ^held_dynamic(held),
        group_by: d.application_id,
        select: {d.application_id, max(d.inserted_at)}
    )
    |> Map.new()
  end

  # `Authority.contains?/2` of `held` over `{:application, d.application_id, d.environment_id}`, as
  # a condition of the statement.
  defp held_dynamic(held) do
    Enum.reduce(held, dynamic(false), fn
      :platform, _acc ->
        dynamic(true)

      {:application, a}, acc ->
        dynamic([d], ^acc or d.application_id == ^a)

      {:application, a, e}, acc ->
        dynamic([d], ^acc or (d.application_id == ^a and d.environment_id == ^e))
    end)
  end
end
