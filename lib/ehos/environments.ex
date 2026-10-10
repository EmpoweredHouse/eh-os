defmodule Ehos.Environments do
  @moduledoc """
  The environments EHOS knows about, and their objects in the cluster (D-55, D-58).

  An environment is a row that bindings and credentials name, and an `EhosEnvironment` object in
  `ehos-system`, which the operator realises as the namespace `ehos-env-<name>`. Creating one and
  removing one are decisions that need `ehos.environment.manage` on the whole platform, and each is
  recorded, allowed or refused. The object is written inside the decision's transaction, so an API
  server that refuses it or cannot be reached refuses the decision and changes nothing here.

  A removed environment keeps its row, which the audit record references, with `removed_at` set.
  Every function here that finds or lists environments leaves it out, and its name is free again
  once its object is gone from the cluster (D-58).
  """

  import Ecto.Query, warn: false

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.VersionInForce
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding
  alias Ehos.Environments.{Cluster, Environment}
  alias Ehos.Repo
  alias Ehos.Resources

  # Checked against the catalogue when this module compiles, so a misspelt name does not compile.
  @manage Authority.capability!("ehos.environment.manage")

  @typedoc "Why creating or removing an environment was refused."
  @type refusal ::
          :forbidden
          | :not_found
          | :being_removed
          | :in_use
          | :cluster_refused
          | :schema_too_long
          | Ecto.Changeset.t()

  @doc "The environments that are not removed, as a query to build on."
  @spec current() :: Ecto.Query.t()
  def current, do: from(e in Environment, where: is_nil(e.removed_at))

  @doc "Whether `scope`'s person may create and remove environments."
  @spec manage?(Scope.t() | nil) :: boolean()
  def manage?(%Scope{person: person}), do: Authority.allowed?(person, @manage, :platform)
  def manage?(nil), do: false

  @doc """
  Creates an environment from its `name` and `type`, and writes its `EhosEnvironment`, as a
  decision of `scope` (D-58).

  The console's person needs `ehos.environment.manage` on the whole platform; the release command
  (`Scope.release/0`) is trusted as the installer. Refused, and recorded as refused, when the name
  is taken or invalid, when an application with a binding of its own would get a schema too long
  for PostgreSQL in it (D-63), when an object of that name is still being removed from the
  cluster, or when the API server refuses the object or cannot be reached.
  """
  @spec create(Scope.t() | nil, map()) :: {:ok, Environment.t()} | {:error, refusal()}
  def create(scope, attrs) do
    changeset = Environment.create_changeset(%Environment{}, attrs)

    entry = [
      capability: @manage,
      # A name and a type refused are only what was typed (D-46); ones accepted are shorter.
      details: %{
        "name" => Audit.given(attrs[:name] || attrs["name"]),
        "type" => Audit.given(attrs[:type] || attrs["type"])
      }
    ]

    Audit.decide(scope, "environment.create", entry, fn ->
      with :ok <- permitted(scope),
           {:ok, environment} <- Repo.insert(changeset),
           :ok <- fits_beside_applications(environment),
           :ok <- not_being_removed(environment.name),
           :ok <- written(environment) do
        {:ok, environment, details: details(environment)}
      end
    end)
  end

  @doc """
  Removes `environment`, as a decision of `scope` (D-58): marks its row removed and deletes its
  `EhosEnvironment`, whose finalizer holds it until the operator has deleted the namespace.

  Refused while anything names the environment: a role binding, a version in force or a resource
  binding. Each is removed first, by its own decision. Refused too when it is already removed, and when the API
  server refuses the deletion or cannot be reached.
  """
  @spec remove(Scope.t() | nil, Environment.t()) :: {:ok, Environment.t()} | {:error, refusal()}
  def remove(scope, %Environment{} = environment) do
    entry = [capability: @manage, details: details(environment)]

    Audit.decide(scope, "environment.remove", entry, fn ->
      # Serialised with every binding and activation there, which lock the row to share it in the
      # transaction that makes something name the environment: nothing can come to name it between
      # the check and the mark. Only this row is held while the cluster is asked. A binding here
      # waits for it while holding the lock every binding takes (D-47), so other bindings wait
      # too, for as long as the cluster takes to answer: at most two of its timeouts.
      with :ok <- permitted(scope),
           %Environment{} = locked <- lock_current(environment.id, :update),
           :ok <- unused(locked),
           :ok <- deleted(locked.name) do
        removed =
          locked
          |> Ecto.Changeset.change(removed_at: DateTime.utc_now(:second))
          |> Repo.update!()

        {:ok, removed, []}
      else
        nil -> {:error, :not_found}
        refused -> refused
      end
    end)
  end

  @doc """
  Locks the environment with this id for the rest of the transaction, `:share` for a decision
  that makes something name it, `:update` to remove it, and returns it, or nil when it is removed or does not exist. A
  removal waits for the transaction, and one that committed first is seen.
  """
  @spec lock_current(Ecto.UUID.t(), :share | :update) :: Environment.t() | nil
  def lock_current(id, mode \\ :share)

  def lock_current(id, :share),
    do: Repo.one(from e in current(), where: e.id == ^id, lock: "FOR SHARE")

  def lock_current(id, :update),
    do: Repo.one(from e in current(), where: e.id == ^id, lock: "FOR UPDATE")

  defp permitted(%Scope{via: :release}), do: :ok

  defp permitted(scope) do
    if manage?(scope), do: :ok, else: {:error, :forbidden}
  end

  # D-63: refused while an application with a binding of its own would get a schema here that
  # PostgreSQL would cut; checked before the object is written, so nothing reaches the cluster.
  defp fits_beside_applications(environment) do
    case Resources.too_long_in(environment.name) do
      [] ->
        :ok

      schemas ->
        details =
          "too_long"
          |> Resources.listed_details(schemas)
          |> Map.put("longest_name", Resources.longest_environment_name())

        {:error, :schema_too_long, details: details}
    end
  end

  # D-58: a name comes back only once the cluster has removed the environment that had it.
  defp not_being_removed(name) do
    case Cluster.impl().environment_status(name) do
      {:ok, %{deleting: true}} -> {:error, :being_removed}
      # Left by a creation whose commit failed: the object is written over.
      {:ok, _status} -> :ok
      {:error, :not_found} -> :ok
      error -> cluster(error)
    end
  end

  # A write that timed out may have been made all the same: the object says whether it was, so
  # the decision records what the cluster holds rather than what the call answered.
  defp written(environment) do
    case Cluster.impl().apply_environment(environment) do
      {:error, :timeout} = timeout ->
        type = Atom.to_string(environment.type)
        confirmed(environment.name, timeout, &match?({:ok, %{deleting: false, type: ^type}}, &1))

      result ->
        cluster(result)
    end
  end

  defp deleted(name) do
    case Cluster.impl().delete_environment(name) do
      {:error, :timeout} = timeout ->
        confirmed(name, timeout, fn
          {:ok, %{deleting: true}} -> true
          {:error, :not_found} -> true
          _still_there -> false
        end)

      result ->
        cluster(result)
    end
  end

  defp confirmed(name, timeout, done?) do
    if done?.(Cluster.impl().environment_status(name)), do: :ok, else: cluster(timeout)
  end

  defp unused(%Environment{id: id}) do
    named_by =
      for {what, schema} <- [
            role_bindings: RoleBinding,
            versions_in_force: VersionInForce,
            resource_bindings: Ehos.Resources.Binding
          ],
          Repo.exists?(from r in schema, where: r.environment_id == ^id),
          do: Atom.to_string(what)

    if named_by == [],
      do: :ok,
      else: {:error, :in_use, details: %{"named_by" => named_by}}
  end

  defp cluster(:ok), do: :ok

  defp cluster({:error, reason}),
    do: {:error, :cluster_refused, details: %{"cluster" => Ehos.Cluster.describe(reason)}}

  defp details(%Environment{} = environment) do
    %{
      "environment_id" => environment.id,
      "name" => environment.name,
      "type" => Atom.to_string(environment.type)
    }
  end

  @doc """
  What the operator last reported about each environment's object, by name, or
  `{:error, reason}` when the cluster cannot be asked. An environment with no object has no entry.
  """
  @spec statuses() :: {:ok, %{String.t() => Cluster.status()}} | {:error, Ehos.Cluster.error()}
  def statuses, do: Cluster.impl().environment_statuses()

  @doc "What the operator last reported about the environment `name`'s object."
  @spec status(String.t()) :: {:ok, Cluster.status()} | {:error, Ehos.Cluster.error()}
  def status(name), do: Cluster.impl().environment_status(name)

  @doc """
  Writes the object of every environment that is not removed, and returns each one's result, by
  name.

  For an installation upgraded from before 0.3.0, whose environments are rows with no object: nothing
  else writes one, and such an environment cannot be created again while its name is taken, nor
  removed while anything names it. Writing is server-side apply as the governance plane, so an
  object already there gets back the type its row records, whoever changed it. It decides nothing,
  so it records nothing: each environment was decided when it was created (D-58).

  Each object is written while its row is share-locked and found not removed, so a removal made
  while the command runs is either waited for or seen, and an environment removed meanwhile is left
  out rather than brought back. An environment is refused, and nothing is written for it, when its
  name is longer than a namespace allows (`:name_too_long`, a name made before D-55) or its object
  is being deleted (`:being_removed`, D-58); a write that timed out is confirmed as `create/2`'s is.
  """
  @spec write_objects() :: [{String.t(), :ok | {:error, term()}}]
  def write_objects do
    for environment <- list_environments(),
        {:ok, {:written, result}} <- [Repo.transact(fn -> write_current(environment.id) end)],
        do: {environment.name, result}
  end

  defp write_current(id) do
    case lock_current(id, :share) do
      nil -> {:ok, :removed}
      environment -> {:ok, {:written, write_object(environment)}}
    end
  end

  defp write_object(%Environment{name: name} = environment) do
    if String.length(name) > Environment.max_name_length() do
      {:error, :name_too_long}
    else
      with :ok <- not_being_removed(name), do: written(environment)
    end
    |> plain()
  end

  # What the decisions' helpers return, without the details they give the audit record.
  defp plain({:error, :cluster_refused, details: %{"cluster" => message}}),
    do: {:error, {:cluster_refused, message}}

  defp plain(result), do: result

  @doc "A changeset for the form that creates an environment."
  @spec change_environment(map()) :: Ecto.Changeset.t()
  def change_environment(attrs \\ %{}),
    do: Environment.create_changeset(%Environment{}, attrs)

  @doc """
  Inserts an environment's row and nothing else: no decision is recorded and no object written.
  For tests' fixtures only; the console and the release command use `create/2`.
  """
  @spec create_environment(map()) :: {:ok, Environment.t()} | {:error, Ecto.Changeset.t()}
  def create_environment(attrs) do
    %Environment{}
    |> Environment.create_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Every environment that is not removed, in the order of its name, for `scope`, who must hold one of
  D-82's platform capabilities anywhere, as the Environments page asks. A refusal is recorded as
  `environment.read`.
  """
  @spec list(Scope.t() | nil) :: {:ok, [Environment.t()]} | {:error, :forbidden}
  def list(scope) do
    with :ok <- may_read(scope, "environment.read"), do: {:ok, list_environments()}
  end

  @doc "The environment named `name`, not removed, for `scope`, as `list/1` lets them read it."
  @spec fetch(Scope.t() | nil, String.t()) ::
          {:ok, Environment.t()} | {:error, :forbidden | :not_found}
  def fetch(scope, name) when is_binary(name) do
    with :ok <- may_read(scope, "environment.read") do
      case get_environment_by_name(name) do
        nil -> {:error, :not_found}
        environment -> {:ok, environment}
      end
    end
  end

  @doc """
  `:ok` when `scope` holds one of D-82's platform capabilities anywhere, which open the platform's
  environments and resources (`EhosWeb.Authorize`'s `:platform_capabilities`); otherwise the refusal
  is recorded as `action`, naming the capabilities, and `{:error, :forbidden}`.
  """
  @spec may_read(Scope.t() | nil, Audit.action()) :: :ok | {:error, :forbidden}
  def may_read(scope, action) do
    [first | others] = capabilities = Authority.platform_capabilities()

    if Authority.holds_any?(scope && scope.person, capabilities) do
      :ok
    else
      _ =
        Audit.refused(scope, action, :missing_capability,
          capability: first,
          details: %{"or" => others}
        )

      {:error, :forbidden}
    end
  end

  @doc """
  `:ok` when `scope` may create and remove environments, asked before an environment is looked up
  by a name the caller gave, so a caller who may not learns nothing of which names exist; otherwise
  the refusal is recorded as `action`, with what the caller gave as `details` (D-46), and
  `{:error, :forbidden}`. The decision asks again.
  """
  @spec may_manage(Scope.t() | nil, Audit.action(), map()) :: :ok | {:error, :forbidden}
  def may_manage(scope, action, details) do
    if manage?(scope) do
      :ok
    else
      _ = Audit.refused(scope, action, :forbidden, capability: @manage, details: given(details))
      {:error, :forbidden}
    end
  end

  @doc false
  # What a caller gave, as the record keeps it: each value cut as `Audit.given/1` cuts it.
  @spec given(map()) :: map()
  def given(details), do: Map.new(details, fn {key, value} -> {key, Audit.given(value)} end)

  @doc "Lists every environment that is not removed, in the order of its name."
  @spec list_environments() :: [Environment.t()]
  def list_environments do
    Repo.all(from e in current(), order_by: e.name)
  end

  @doc """
  Gets the environment with this id, or nil, also when the id is not a UUID or the environment is
  removed.
  """
  @spec get_environment(String.t()) :: Environment.t() | nil
  def get_environment(id) when is_binary(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.get(current(), id)
      :error -> nil
    end
  end

  @doc "Gets the environment with this name, or nil when there is none or it is removed."
  @spec get_environment_by_name(String.t()) :: Environment.t() | nil
  def get_environment_by_name(name) when is_binary(name) do
    Repo.get_by(current(), name: name)
  end
end
