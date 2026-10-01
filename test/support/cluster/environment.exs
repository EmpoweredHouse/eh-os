# Read before a script the cluster tests run in the governance pod, after administrator.exs
# (first_deployment.exs, deployments.exs). It binds one function, which needs the repository the
# script opens:
#
# - `served_by_shared.(admin, name)` is the environment `name`, of the type production, with the
#   chart's PostgreSQL instance `shared` as its default database and no binding of ledger's own
#   there to another instance. `shared` is classified to serve production (D-57) unless it is
#   already; an instance classified otherwise stops the script, since a class is set once. What a
#   cluster has already, from an earlier run, is used again.

served_by_shared = fn admin, name ->
  alias Ehos.Environments
  alias Ehos.Resources

  resource =
    case Resources.get_resource_by_name("shared") do
      %{serves: nil} = unclassified ->
        {:ok, classified} = Resources.classify(admin, unclassified, :production)
        classified

      %{serves: :production} = classified ->
        classified

      nil ->
        raise "the chart registered no resource shared"

      other ->
        raise "the resource shared serves #{other.serves}, not production, and a class is set once"
    end

  environment =
    case Environments.get_environment_by_name(name) do
      nil ->
        {:ok, created} = Environments.create(admin, %{name: name, type: "production"})
        created

      %{type: :production} = existing ->
        existing

      other ->
        raise "the environment #{name} is #{other.type}, not production"
    end

  # ledger's schema goes on shared: as the environment's default, and with no binding of its own
  # there to another instance.
  bindings = for b <- Resources.bindings(environment), b.kind == resource.kind, do: b

  case Enum.find(bindings, &is_nil(&1.application_id)) do
    nil -> {:ok, _bound} = Resources.bind_default(admin, environment, resource)
    %{resource_id: id} when id == resource.id -> :ok
    other -> raise "#{name}'s default #{other.kind} is #{other.resource.name}, not shared"
  end

  for %{application: %{name: "ledger"}, resource: %{name: other}} <- bindings,
      other != "shared",
      do: raise("ledger has a binding of its own in #{name}, to #{other}")

  environment
end
