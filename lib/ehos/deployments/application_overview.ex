defmodule Ehos.Deployments.ApplicationOverview do
  @moduledoc false

  # What the application's page shows of its versions and environments, with the deployments in
  # force and the first deployment of each version (#1129). Its callers name Ehos.Deployments,
  # where each function is documented.

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{Application, ManifestVersion, VersionInForce}
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Principals
  alias Ehos.Repo

  @register "ehos.application.register"

  @spec overview?(Scope.t() | nil, Application.t()) :: boolean()
  def overview?(scope, %Application{id: application_id}),
    do: scope |> overview_held() |> overview_of?(application_id)

  # What overview/2 and overview?/2 ask alike.
  defp overview_held(nil), do: Authority.scopes(nil, @register)
  defp overview_held(scope), do: Authority.scopes(scope.person, @register)

  defp overview_of?(held, application_id),
    do: Enum.any?(held, &Applications.within_application?(&1, application_id))

  @spec overview(Scope.t() | nil, Application.t()) ::
          {:ok, Ehos.Deployments.application_overview()} | {:error, :forbidden}
  def overview(scope, %Application{id: application_id} = application) do
    held = overview_held(scope)

    if overview_of?(held, application_id) do
      environments = overview_environments(held, application_id)

      listed =
        Map.new(environments, fn {environment, _f, _d} -> {environment.id, environment} end)

      put =
        put_in_force_events(
          application_id,
          for({environment, %VersionInForce{}, _d} <- environments, do: environment.id)
        )

      versions = Applications.list_versions(application)
      arrived = arrivals(held, application_id, listed)

      labels =
        Principals.labels(
          for({_e, %{activated_by_id: id}, _d} <- environments, do: id) ++
            for({_id, {_how, event, deployment}} <- put, do: decided_by(event, deployment)) ++
            arrived_ids(arrived, versions)
        )

      environments =
        for {environment, forced, deployment} <- environments do
          %{
            id: environment.id,
            environment: environment,
            in_force: forced && forced.manifest_version,
            put_in_force: forced && how_put_in_force(forced, put[environment.id], labels),
            deployed: deployment
          }
        end

      arrived = Map.put(arrived, :labels, labels)

      {:ok,
       %{
         versions: overview_versions(versions, environments, arrived),
         environments: environments
       }}
    else
      {:error, :forbidden}
    end
  end

  # The environments listed, each with the version in force there and the deployment in force, or
  # nil. Someone bound in some environments sees only those; an ephemeral environment of another
  # application is never this one's, whatever the binding reaches (D-98, #647).
  defp overview_environments(held, application_id) do
    in_force =
      Repo.all(
        from f in VersionInForce,
          where: f.application_id == ^application_id,
          preload: :manifest_version
      )
      |> Map.new(&{&1.environment_id, &1})

    deployed = Ehos.Deployments.in_force_by_environment(application_id)

    for environment <- Environments.list_environments(),
        Environments.of_application?(environment, application_id),
        Enum.any?(held, &Authority.contains?(&1, {:application, application_id, environment.id})) do
      {environment, in_force[environment.id], deployed[environment.id]}
    end
  end

  # The latest allowed event in each environment that put a version in force: an activation from
  # before D-154, or a deployment's or a promotion's decision, whose details carry the activation. A
  # rotation puts nothing in force. Read from the record because the version in force says only who
  # and when, the same for both (#1129).
  defp put_in_force_events(_application_id, []), do: %{}

  defp put_in_force_events(application_id, environment_ids) do
    # One read for each environment, newest first along audit_events_put_in_force_index, which
    # holds only these events: it stops at the first that names the activation. A DISTINCT ON, or
    # the index of the whole record, read the environment's sign-ins and exchanges as well.
    events =
      for environment_id <- environment_ids,
          event =
            Repo.one(
              from e in Audit.Event,
                where:
                  e.application_id == ^application_id and e.environment_id == ^environment_id,
                where: e.outcome == :allowed,
                where:
                  e.action in ["manifest.activate", "deployment.deploy", "promotion.approve"],
                where:
                  e.action == "manifest.activate" or
                    (e.action in ["deployment.deploy", "promotion.approve"] and
                       fragment("? \\? 'activation'", e.details)),
                order_by: [desc: e.occurred_at, desc: e.id],
                limit: 1
            ),
          do: event

    deployments =
      events
      |> Enum.flat_map(&List.wrap(deployment_id(&1)))
      |> Ehos.Deployments.get_deployments()

    Map.new(events, fn event ->
      how = if event.action == "manifest.activate", do: :activation, else: :deployment
      {event.environment_id, {how, event, deployments[deployment_id(event)]}}
    end)
  end

  defp deployment_id(%Audit.Event{details: %{"deployment_id" => id}}) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> id
      :error -> nil
    end
  end

  defp deployment_id(_event), do: nil

  defp how_put_in_force(_forced, {:activation, event, _deployment}, labels),
    do: %{
      how: :activation,
      by: label(labels, event.actor_id),
      at: event.occurred_at,
      deployment: nil
    }

  # The one who decided it: who approved the promotion, or the person who deployed, which a
  # pipeline's record names as its deployment identity (D-110).
  defp how_put_in_force(_forced, {:deployment, event, deployment}, labels),
    do: %{
      how: :deployment,
      by: label(labels, decided_by(event, deployment)),
      at: event.occurred_at,
      deployment: deployment
    }

  defp how_put_in_force(forced, nil, labels),
    do: %{
      how: nil,
      by: label(labels, forced.activated_by_id),
      at: forced.activated_at,
      deployment: nil
    }

  defp decided_by(%Audit.Event{action: "promotion.approve"} = event, _deployment),
    do: event.actor_id

  defp decided_by(_event, %{deployed_by_id: id}), do: id
  defp decided_by(event, nil), do: event.actor_id

  defp label(labels, id) do
    case labels[id] do
      %{label: label} -> label
      nil -> nil
    end
  end

  # The digest of each version submitted on its own, to whoever submitted it first: a deployment
  # records the version it carries without a submission.
  defp submitted_alone(application_id) do
    Repo.all(
      from e in Audit.Event,
        # A submission is the application's, in no environment, which the index then narrows to.
        where: e.application_id == ^application_id and is_nil(e.environment_id),
        where: e.action == "manifest.submit",
        where: e.outcome == :allowed and fragment("?->>'outcome' = 'created'", e.details),
        select: {fragment("?->>'digest'", e.details), e.actor_id}
    )
    |> Map.new()
  end

  # #1129: who submitted a version is in the application's own record, which someone who holds the
  # capability in some environments only does not read (Ehos.Audit); and a deployment in an
  # environment not listed is not named, nor who decided it.
  defp arrivals(held, application_id, listed) do
    wide? = Enum.any?(held, &Authority.contains?(&1, {:application, application_id}))

    # Who submitted it is left out, not that it was submitted on its own.
    submitted = submitted_alone(application_id)

    %{
      wide?: wide?,
      submitted:
        if(wide?, do: submitted, else: Map.new(submitted, fn {digest, _} -> {digest, nil} end)),
      first: application_id |> Ehos.Deployments.first_by_version() |> named(listed, wide?)
    }
  end

  defp arrived_ids(%{wide?: wide?, submitted: submitted, first: first}, versions) do
    deployers = for {_id, {deployment, _environment}} <- first, do: deployment.deployed_by_id
    submitters = if wide?, do: Enum.map(versions, & &1.submitted_by_id), else: []
    deployers ++ Enum.reject(Map.values(submitted), &is_nil/1) ++ submitters
  end

  # Each first deployment with its environment: for someone who holds the capability for the whole
  # application, any of its environments, removed ones included; for anyone else, a listed one, and
  # one in an environment not listed keeps only that it was one.
  defp named(first, listed, wide?) do
    listed =
      if wide? do
        ids = for {_id, deployment} <- first, do: deployment.environment_id
        Map.new(Repo.all(from e in Environment, where: e.id in ^ids), &{&1.id, &1})
      else
        listed
      end

    Map.new(first, fn {version_id, deployment} ->
      case listed[deployment.environment_id] do
        nil -> {version_id, :unlisted}
        environment -> {version_id, {deployment, environment}}
      end
    end)
  end

  defp overview_versions(versions, environments, arrived) do
    # Each version with the one before it, newest first, and nil for the first.
    pairs = Enum.chunk_every(Enum.map(versions, &ManifestVersion.authority/1) ++ [nil], 2, 1)

    for {{version, [authority, before]}, index} <- Enum.with_index(Enum.zip(versions, pairs)) do
      %{
        id: version.id,
        version: version,
        roles: Applications.described_roles(authority),
        egress: Applications.egress(authority),
        latest: index == 0,
        in_force_in:
          for(e <- environments, e.in_force && e.in_force.id == version.id, do: name(e)),
        deployed_in:
          for(
            e <- environments,
            e.deployed && e.deployed.manifest_version_id == version.id,
            do: name(e)
          ),
        arrived: arrived(version, arrived),
        changes: before && Applications.diff(before, authority)
      }
    end
  end

  defp name(%{environment: environment}), do: environment.name

  defp arrived(version, %{submitted: submitted, first: first, labels: labels} = arrived) do
    case {Map.fetch(submitted, version.digest), first[version.id]} do
      {{:ok, actor_id}, _first} ->
        %{how: :submitted, by: label(labels, actor_id), environment: nil}

      {:error, {deployment, environment}} ->
        %{
          how: :deployment,
          by: label(labels, deployment.deployed_by_id),
          environment: environment.name
        }

      {:error, :unlisted} ->
        %{how: :deployment, by: nil, environment: nil}

      # Someone who holds it in some environments only is not told who submitted it.
      {:error, nil} ->
        by = if arrived.wide?, do: label(labels, version.submitted_by_id)
        %{how: :submitted, by: by, environment: nil}
    end
  end

  @spec versions(Scope.t() | nil, String.t()) ::
          {:ok, Application.t(), Ehos.Deployments.application_overview()}
          | {:error, :forbidden | :no_application}
  def versions(scope, name) when is_binary(name) do
    given = %{"application" => Audit.given(name)}

    case Applications.named(scope, name) do
      {:ok, application} ->
        versions_of(scope, application, given)

      {:error, :forbidden} = refused ->
        _ = refuse_read(scope, given, [])
        refused

      {:error, :no_application} = nothing ->
        nothing
    end
  end

  defp versions_of(scope, application, given) do
    case overview(scope, application) do
      {:ok, overview} ->
        {:ok, application, overview}

      {:error, :forbidden} = refused ->
        _ = refuse_read(scope, given, scope: {:application, application.id})
        refused
    end
  end

  defp refuse_read(scope, details, entry),
    do:
      Audit.refused(
        scope,
        "manifest.read",
        :missing_capability,
        Keyword.merge([capability: @register, details: details], entry)
      )
end
