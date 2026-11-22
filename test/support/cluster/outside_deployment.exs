# Run by test/cluster/external_resource_test.exs in the governance pod, with `bin/ehos eval`, after a
# prelude that binds `action`, `environment`, and for "deploy" `resource`, `image` and `manifest`,
# and after administrator.exs and environment.exs. The release is not started there, so this starts
# Ehos.PubSub, which a decision broadcasts its moves on, and opens the repository itself, as
# Ehos.Release does. It prints one line, `OUTSIDE <json>`.
#
# - `"deploy"`: deploys the image with the manifest, as an administrator through
#   `Ehos.Deployments.deploy/5` as the console does, in `environment`, ephemeral and of no
#   application, as only the release command makes one (D-98), whose default PostgreSQL is
#   `resource`, a database outside the installation the chart lists (D-170). The resource is
#   classified to serve non-production environments unless it is already; one classified otherwise
#   stops the script, since a class is set once. Prints the deployment.
# - `"bind"`: makes `environment` as "deploy" does and binds its default PostgreSQL to `resource`,
#   with no deployment: a resource binding names the resource (D-187). Prints `bound`.
# - `"remove"`: removes `environment` as the release command does (D-133), when it is there.
# - `"left"`: given `resource` alone, prints how many resource bindings name it and the details of
#   each `resource.left` audit event about it, what a teardown left there (D-192).
#
# The environment counts against the installation's six ephemeral ones (D-98) until the test
# removes it.

alias Ehos.Accounts.Scope
alias Ehos.Deployments
alias Ehos.Environments
alias Ehos.Repo
alias Ehos.Resources

given = Map.new(binding())

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

classified = fn admin, name ->
  case Resources.get_resource_by_name(name) do
    %{serves: nil} = unclassified ->
      {:ok, classified} = Resources.classify(admin, unclassified, :non_production)
      classified

    %{serves: :non_production, provider: "external"} = classified ->
      classified

    nil ->
      raise "the chart registered no resource #{name}"

    other ->
      raise "the resource #{name} is #{other.provider} and serves #{other.serves}; a class is " <>
              "set once"
  end
end

bound = fn admin, there, resource ->
  case Enum.find(
         Resources.bindings(there),
         &(&1.kind == resource.kind and is_nil(&1.application_id))
       ) do
    nil -> {:ok, _bound} = Resources.bind_default(admin, there, resource)
    %{resource_id: id} when id == resource.id -> :ok
    other -> raise "#{there.name}'s default #{other.kind} is another resource"
  end

  there
end

environment_for = fn name ->
  case Environments.get_environment_by_name(name) do
    nil ->
      {:ok, created} =
        Ehos.EnvironmentLifecycle.create(Scope.release(), %{name: name, type: "ephemeral"})

      created

    existing ->
      kept.(existing)
  end
end

decided = fn
  {:ok, deployment} ->
    Jason.encode!(Map.take(deployment, [:id, :state, :failure, :image, :object]))

  refused ->
    raise "the deployment was refused: #{inspect(refused)}"
end

removed = fn
  nil ->
    Jason.encode!(%{removed: false})

  there ->
    {:ok, _removed} = Ehos.EnvironmentLifecycle.remove(Scope.release(), there, nil)
    Jason.encode!(%{removed: true})
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    case given.action do
      "deploy" ->
        admin = Scope.for_person(administrator.())
        resource = classified.(admin, given.resource)
        there = bound.(admin, environment_for.(given.environment), resource)
        decided.(Deployments.deploy(admin, there, given.image, given.manifest))

      "bind" ->
        admin = Scope.for_person(administrator.())
        resource = classified.(admin, given.resource)
        _there = bound.(admin, environment_for.(given.environment), resource)
        Jason.encode!(%{bound: true})

      "remove" ->
        removed.(Environments.get_environment_by_name(given.environment))

      "left" ->
        import Ecto.Query
        resource = Resources.get_resource_by_name(given.resource)

        Jason.encode!(%{
          bindings:
            Repo.aggregate(
              from(b in Resources.Binding, where: b.resource_id == ^resource.id),
              :count
            ),
          left:
            Repo.all(
              from e in Ehos.Audit.Event,
                where:
                  e.action == "resource.left" and
                    fragment("?->>'resource'", e.details) == ^given.resource,
                select: e.details
            )
        })
    end
  end)

IO.puts("OUTSIDE " <> printed)
