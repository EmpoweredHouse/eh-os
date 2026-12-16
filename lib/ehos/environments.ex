defmodule Ehos.Environments do
  @moduledoc """
  Keeps the environments EHOS knows about, and their objects in the cluster (D-55, D-58).

  An environment is a row that bindings and credentials name, and an `EhosEnvironment` object in
  `ehos-system`, which the operator realises as the namespace `ehos-env-<name>`. Extending one is a
  decision of this context; creating one, setting its quota and removing one are decisions of
  `Ehos.EnvironmentLifecycle`, which reaches the contexts above this one and uses what this one
  keeps: who may decide (`permitted/1`, `deploys/2`, `may_remove/2`), the row's lock
  (`lock_current/2`) and its object (`written/1`, `not_being_removed/1`, `delete_object/1`). Each
  is recorded, allowed or refused. The object is written inside the decision's transaction, so an
  API server that refuses it or cannot be reached refuses the decision and changes nothing here.

  Who decides:

    * a production environment is created by whoever holds `ehos.environment.manage` on the whole
      platform, and removed only by whoever holds `ehos.environment.remove_production` there;
    * an ephemeral environment belongs to one application, and whoever holds
      `ehos.application.deploy` on it creates it from a template, extends it (`extend/3`) and
      removes it; the installation caps how many there are (`Ehos.Environments.Ephemeral`);
    * an ephemeral environment of no application, which only the release command makes (and
      which an older installation may have), is extended and removed by whoever holds
      `ehos.environment.manage` on the whole platform.

  Removing an ephemeral environment, or its expiry, takes it down whole: every deployment there
  withdrawn, whichever application it is of. A person removing an environment confirms it by its
  name, so none is removed by a stray click.

  A removed environment keeps its row, which the audit record references, with `removed_at` set.
  Every function here that finds or lists environments leaves it out, and its name is free again
  once its object is gone from the cluster.
  """

  use Boundary,
    deps: [Ehos.Accounts, Ehos.Audit, Ehos.Authority, Ehos.Clock, Ehos.Repo],
    exports: [
      Cluster,
      Environment,
      Ephemeral,
      Quotas,
      ShownStatus,
      ShownStatusImpl,
      Template,
      TemplateBinding,
      TemplatePeopleAgreement,
      TemplateRoleEntry,
      TemplateServiceEntry,
      Templates
    ]

  import Ecto.Query, warn: false

  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Environments.{Cluster, Environment, Ephemeral, ShownStatus, Templates}
  alias Ehos.Repo

  # Checked against the catalogue when this module compiles, so a misspelt name does not compile.
  @manage Authority.capability!("ehos.environment.manage")
  @remove_production Authority.capability!("ehos.environment.remove_production")
  @deploy Authority.capability!("ehos.application.deploy")

  @typedoc """
  Why extending an environment, or a step this context takes for a decision about one, was
  refused.
  """
  @type refusal ::
          :forbidden
          | :not_found
          | :not_ephemeral
          | :expiry_too_long
          | :invalid_expiry
          | :being_removed
          | :cluster_refused

  @doc "The environments that are not removed, as a query to build on."
  @spec current() :: Ecto.Query.t()
  def current, do: from(e in Environment, where: is_nil(e.removed_at))

  @doc "How many environments are not removed, as the license report counts them (D-212)."
  @spec count() :: non_neg_integer()
  def count, do: Repo.aggregate(current(), :count)

  @doc "Whether `scope`'s person may create and remove environments."
  @spec manage?(Scope.t() | nil) :: boolean()
  def manage?(%Scope{person: person}), do: Authority.allowed?(person, @manage, :platform)
  def manage?(nil), do: false

  @doc """
  `query` of environments narrowed to those `scope` may read where a count of ephemeral
  environments is shown (D-156): a pull request's credential reads only its own preview, and any
  other deployment identity none, so a pipeline learns no other run's names (D-121). A person or
  an agent reads them all once they hold a platform capability (D-82), as the Environments page
  lists them. It is the filter of a count only: `list/1` reads by other rules.
  """
  @spec readable(Scope.t() | nil, Ecto.Queryable.t()) :: Ecto.Query.t()
  def readable(%Scope{deployment_identity: %{application_id: app, reaches: pinned}}, query)
      when is_binary(pinned) and pinned != "",
      do: where(query, [e], e.application_id == ^app and e.name == ^pinned)

  def readable(%Scope{deployment_identity: %{}}, query), do: where(query, false)

  def readable(scope, query) do
    if reads_environments?(scope, Authority.platform_capabilities()),
      do: query,
      else: where(query, false)
  end

  @doc """
  Whether `scope` may deploy the application `application_id`: a person, or a deployment
  identity, which `Ehos.Authority` allows only its own application (D-110).
  """
  @spec deploys(Scope.t() | nil, Ecto.UUID.t()) :: :ok | {:error, :forbidden}
  def deploys(scope, application_id) do
    case Scope.principal(scope) do
      nil ->
        {:error, :forbidden}

      principal ->
        if Authority.allowed?(principal, @deploy, {:application, application_id}),
          do: :ok,
          else: {:error, :forbidden}
    end
  end

  @doc """
  Extends an ephemeral environment's life to `expires_in` seconds from now, at most the
  installation's maximum, or its default when nil, as a decision of `scope`, who needs
  `ehos.application.deploy` on its application (D-98), or `ehos.environment.manage` on the whole
  platform for one that belongs to none (D-133), which an extension gives an expiry if it had none.
  It may be extended again and again; each time its life is counted from then. Refused for a
  production environment (`:not_ephemeral`).
  """
  @spec extend(Scope.t() | nil, Environment.t(), term()) ::
          {:ok, Environment.t()} | {:error, refusal()}
  def extend(scope, %Environment{} = environment, expires_in) do
    entry = [
      capability: extension_capability(environment),
      scope:
        if(environment.application_id,
          do: {:application, environment.application_id},
          else: :platform
        ),
      details: Map.put(details(environment), "expires_in", Audit.given(expires_in))
    ]

    Audit.decide(scope, "environment.extend", entry, fn ->
      with %Environment{} = locked <- lock_current(environment.id, :update),
           :ok <- may_extend(scope, locked),
           now = DateTime.truncate(Ehos.Clock.current().utc_now(), :second),
           {:ok, expires_at} <- Ephemeral.expires_at(now, expires_in) do
        extended =
          locked
          |> Ecto.Changeset.change(expires_at: expires_at, extended_at: now)
          |> Repo.update!()

        {:ok, extended,
         details: %{
           "expires_at" => DateTime.to_iso8601(expires_at),
           "was" => iso8601(locked.expires_at)
         }}
      else
        nil -> {:error, :not_found}
        refused -> refused
      end
    end)
  end

  defp owner(%Environment{application_id: nil}), do: {:error, :not_ephemeral}

  defp owner(%Environment{application_id: id}), do: {:ok, id}

  # D-98: a deployer of its application, reaching it; D-133: one of no application, its manager.
  defp may_extend(scope, %Environment{type: :ephemeral, application_id: nil}),
    do: permitted(scope)

  # `extendable/2` asks the same for Home's list of environments, with `deploys/2` once per
  # application: a check added here goes there too.
  defp may_extend(scope, environment) do
    with {:ok, application_id} <- owner(environment),
         :ok <- deploys(scope, application_id),
         do: reached(scope, environment)
  end

  defp iso8601(nil), do: nil
  defp iso8601(%DateTime{} = at), do: DateTime.to_iso8601(at)

  defp extension_capability(%Environment{type: :ephemeral, application_id: nil}), do: @manage
  defp extension_capability(%Environment{}), do: @deploy

  @doc """
  Whether `scope` may make an ephemeral environment of `application` now (D-98, D-156): it may
  deploy the application, as `Ehos.EnvironmentLifecycle.create_ephemeral/2` asks, and the
  installation has an environment template to make it from. The console offers making one only
  then.
  """
  @spec makes_ephemeral?(Scope.t() | nil, %{:id => Ecto.UUID.t(), optional(atom()) => term()}) ::
          boolean()
  def makes_ephemeral?(scope, %{id: application_id}),
    do: deploys(scope, application_id) == :ok and Repo.exists?(Templates.current())

  @doc """
  Whether `scope` may extend `environment`: an ephemeral one, by a deployer of its application, or
  by whoever holds `ehos.environment.manage` for one of no application (D-133).
  """
  @spec extend?(Scope.t() | nil, Environment.t()) :: boolean()
  def extend?(scope, %Environment{type: :ephemeral} = environment),
    do: may_extend(scope, environment) == :ok

  def extend?(_scope, _environment), do: false

  @doc """
  The ids among `ids` of production environments that are not removed. It asks nothing of who
  calls it, so a caller passes only ids of environments the person was already shown.
  """
  @spec production_ids([Ecto.UUID.t()]) :: [Ecto.UUID.t()]
  def production_ids([]), do: []

  def production_ids(ids) when is_list(ids),
    do: Repo.all(from e in current(), where: e.id in ^ids and e.type == :production, select: e.id)

  @doc "The ephemeral environments not removed of the applications `application_ids`."
  @spec ephemeral_of([Ecto.UUID.t()]) :: [Environment.t()]
  def ephemeral_of(application_ids) do
    Repo.all(
      from e in current(),
        where: e.type == :ephemeral and e.application_id in ^application_ids
    )
  end

  @doc """
  The ephemeral environments of the applications `application_ids` in the last quarter of their
  life at `now`, which `scope` may extend (`extend?/2`), the soonest to end first, each with its
  application, for Home (#2369). Their life runs from their creation or their last extension to
  `expires_at`; one already past it is left out.
  """
  @spec ending_soon(Scope.t() | nil, [Ecto.UUID.t()], DateTime.t()) :: [Environment.t()]
  def ending_soon(_scope, [], _now), do: []

  def ending_soon(scope, application_ids, now) do
    from(e in current(),
      where:
        e.type == :ephemeral and e.application_id in ^application_ids and
          not is_nil(e.expires_at) and e.expires_at > ^now,
      order_by: [asc: e.expires_at, asc: e.name],
      preload: :application
    )
    |> Repo.all()
    |> Enum.filter(&last_quarter?(&1, now))
    |> extendable(scope)
  end

  # `extend?/2` for each environment, with the capability asked once per application rather than
  # once per environment: only `reached/2` depends on the environment itself.
  defp extendable(environments, scope) do
    deploys =
      for %Environment{application_id: id} <- Enum.uniq_by(environments, & &1.application_id),
          deploys(scope, id) == :ok,
          into: MapSet.new(),
          do: id

    Enum.filter(
      environments,
      &(MapSet.member?(deploys, &1.application_id) and reached(scope, &1) == :ok)
    )
  end

  defp last_quarter?(%Environment{expires_at: ends} = environment, now) do
    from = environment.extended_at || environment.inserted_at
    life = DateTime.diff(ends, from)
    DateTime.compare(now, DateTime.add(ends, -div(life, 4))) != :lt
  end

  @doc """
  Whether `scope` may remove `environment` (D-100), as `Ehos.EnvironmentLifecycle.remove/3` asks
  before anything else: the console offers removal only to those who may.
  """
  @spec remove?(Scope.t() | nil, Environment.t()) :: boolean()
  def remove?(scope, environment), do: may_remove(scope, environment) == :ok

  @doc """
  Whether `scope` may remove `environment` (D-100, D-133): `:ok`, or the refusal
  `Ehos.EnvironmentLifecycle.remove/3` records. For a production environment, whoever holds
  `ehos.environment.remove_production`; for an ephemeral one, whoever holds
  `ehos.application.deploy` on its application, or `ehos.environment.manage` for one that belongs
  to none; the release command, any.
  """
  @spec may_remove(Scope.t() | nil, Environment.t()) :: :ok | {:error, :forbidden | :not_found}
  def may_remove(%Scope{via: :release}, _environment), do: :ok

  def may_remove(%Scope{person: %{} = person}, %Environment{type: :production}) do
    if Authority.allowed?(person, @remove_production, :platform),
      do: :ok,
      else: {:error, :forbidden}
  end

  # Asked of the scope alone: EhosWeb.EnvironmentsLive.removable_on_own_page/2 asks it once for
  # every environment of no application.
  def may_remove(scope, %Environment{type: :ephemeral, application_id: nil}),
    do: permitted(scope)

  def may_remove(scope, %Environment{type: :ephemeral} = environment) do
    {:ok, application_id} = owner(environment)

    with :ok <- deploys(scope, application_id), do: reached(scope, environment)
  end

  def may_remove(_scope, _environment), do: {:error, :forbidden}

  # D-121: a pull request's credential acts on its own preview alone, whichever way it was found.
  defp reached(%Scope{deployment_identity: %{reaches: pinned}}, %Environment{name: name})
       when is_binary(pinned) and pinned != name,
       do: {:error, :not_found}

  defp reached(_scope, _environment), do: :ok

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

  @doc """
  Whether `scope` may decide for every environment: `:ok` for the release command and for whoever
  holds `ehos.environment.manage` on the whole platform, else `{:error, :forbidden}`.
  """
  @spec permitted(Scope.t() | nil) :: :ok | {:error, :forbidden}
  def permitted(%Scope{via: :release}), do: :ok

  def permitted(scope) do
    if manage?(scope), do: :ok, else: {:error, :forbidden}
  end

  @doc """
  Whether the name `name` is free of an environment's object (D-58): `:ok` when the cluster has none
  being deleted, `{:error, :being_removed}` while one is, else the refusal a decision records. One
  left by a creation whose commit failed is written over.
  """
  @spec not_being_removed(String.t()) ::
          :ok | {:error, :being_removed} | {:error, :cluster_refused, [details: map()]}
  def not_being_removed(name) do
    case Cluster.current().environment_status(name) do
      {:ok, %{deleting: true}} -> {:error, :being_removed}
      # Left by a creation whose commit failed: the object is written over.
      {:ok, _status} -> :ok
      {:error, :not_found} -> :ok
      error -> cluster(error)
    end
  end

  @doc """
  Writes `environment`'s object, as the step of a decision that creates or changes it: `:ok`
  once the cluster holds it, else the refusal the decision records. A write that timed out may
  have been made all the same: the object says whether it was, so the decision records what the
  cluster holds rather than what the call answered. Nothing here records it: its callers are the
  decisions of `Ehos.EnvironmentLifecycle` and this context's `write_objects/0`.
  """
  @spec written(Environment.t()) :: :ok | {:error, :cluster_refused, [details: map()]}
  def written(environment) do
    case Cluster.current().apply_environment(environment) do
      {:error, :timeout} = timeout ->
        type = Atom.to_string(environment.type)
        confirmed(environment.name, timeout, &match?({:ok, %{deleting: false, type: ^type}}, &1))

      result ->
        cluster(result)
    end
  end

  @doc """
  Deletes the object of the environment `name`, as the step of a decision that removes it (D-58,
  D-100): `:ok` once the cluster holds it deleting or gone, which a timed-out call is asked again
  for, else the refusal the decision records. Nothing here records it: its callers are the
  decisions `Ehos.EnvironmentLifecycle.remove/3` and `expire/2`.
  """
  @spec delete_object(String.t()) :: :ok | {:error, :cluster_refused, [details: map()]}
  def delete_object(name) do
    case Cluster.current().delete_environment(name) do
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
    if done?.(Cluster.current().environment_status(name)), do: :ok, else: cluster(timeout)
  end

  defp cluster(:ok), do: :ok

  defp cluster({:error, reason}),
    do: {:error, :cluster_refused, details: %{"cluster" => Ehos.Cluster.describe(reason)}}

  @doc "What a decision about `environment` records of it."
  @spec details(Environment.t()) :: %{String.t() => term()}
  def details(%Environment{} = environment) do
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
  def statuses, do: Cluster.current().environment_statuses()

  @doc "What the operator last reported about the environment `name`'s object."
  @spec status(String.t()) :: {:ok, Cluster.status()} | {:error, Ehos.Cluster.error()}
  def status(name), do: Cluster.current().environment_status(name)

  @doc """
  `status/1` as the console's pages show it: read from the cluster at most once in 20 seconds on
  a node, for every page that shows the environment `name` (`Ehos.Environments.ShownStatus`).
  """
  @spec shown_status(String.t()) :: {:ok, Cluster.status()} | {:error, term()}
  def shown_status(name), do: ShownStatus.current().read(name, fn -> status(name) end)

  @doc """
  Forgets what the pages were shown of the environment `name`, after a change they must show at
  their next read, such as a request about a parked message.
  """
  @spec forget_shown_status(String.t()) :: :ok
  def forget_shown_status(name), do: ShownStatus.current().forget(name)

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
  is being deleted (`:being_removed`, D-58); a write that timed out is confirmed as a creation's is.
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
  For tests' fixtures only; the console and the release command use
  `Ehos.EnvironmentLifecycle.create/2`.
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
      visible_found(scope, name)
    end
  end

  defp visible_found(scope, name) do
    case visible_named(scope, name) do
      nil -> {:error, :not_found}
      environment -> {:ok, environment}
    end
  end

  # D-110: a pipeline reads environments while it may make one of its application's, which its
  # first run does before any exists; which it may then see is visible_named/2's to say.
  defp reads_environments?(%Scope{deployment_identity: %{application_id: app}} = scope, _caps),
    do: Authority.allowed?(Scope.principal(scope), @deploy, {:application, app})

  defp reads_environments?(scope, capabilities),
    do: Authority.holds_any?(Scope.principal(scope), capabilities)

  @doc """
  The environment named `name`, not removed, as `scope` may name it: any for a person, and for a
  deployment identity only an ephemeral one of its application, so it learns no other's name
  (D-110). Nil otherwise. It decides no capability.
  """
  @spec visible_named(Scope.t() | nil, term()) :: Environment.t() | nil
  def visible_named(%Scope{deployment_identity: %{application_id: app} = identity}, name) do
    case get_environment_by_name(name) do
      %Environment{type: :ephemeral, application_id: ^app} = environment ->
        # D-121: a pull request's credential sees its own preview alone.
        if identity.reaches in [nil, environment.name], do: environment

      _other ->
        nil
    end
  end

  def visible_named(_scope, name) when is_binary(name), do: get_environment_by_name(name)
  def visible_named(_scope, _name), do: nil

  @doc """
  The ids of the ephemeral environments of the application `application_id` that are not removed,
  ordered by name: what a deployment identity of it reaches (D-110). With a `name`, only the one
  of them named so, which a pull request's credential is pinned to (D-121).
  """
  @spec ephemeral_ids(Ecto.UUID.t(), String.t() | nil) :: [Ecto.UUID.t()]
  def ephemeral_ids(application_id, name) do
    from(e in current(),
      where: e.application_id == ^application_id and e.type == :ephemeral,
      order_by: e.name,
      select: e.id
    )
    |> named(name)
    |> Repo.all()
  end

  @doc """
  Whether the environment `environment_id` is one of `ephemeral_ids/2`'s, asked of it alone in one
  query: an ephemeral environment of the application `application_id`, not removed, and named
  `name` when one is given (D-110, D-121).
  """
  @spec ephemeral_id?(Ecto.UUID.t(), String.t() | nil, Ecto.UUID.t()) :: boolean()
  def ephemeral_id?(application_id, name, environment_id) do
    from(e in current(),
      where:
        e.id == ^environment_id and e.application_id == ^application_id and e.type == :ephemeral
    )
    |> named(name)
    |> Repo.exists?()
  end

  defp named(query, nil), do: query
  defp named(query, name), do: from(e in query, where: e.name == ^name)

  @doc """
  `:ok` when `scope` holds one of D-82's platform capabilities anywhere, which open the platform's
  environments and resources (`EhosWeb.Authorize`'s `:platform_capabilities`); otherwise the refusal
  is recorded as `action`, naming the capabilities, and `{:error, :forbidden}`.
  """
  @spec may_read(Scope.t() | nil, Audit.action()) :: :ok | {:error, :forbidden}
  def may_read(scope, action) do
    [first | others] = capabilities = Authority.platform_capabilities()

    if reads_environments?(scope, capabilities) do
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

  @doc """
  Whether `environment` may hold anything of the application `application_id` (D-98): any that
  is not an ephemeral environment of another application. A binding for the whole application
  reaches every environment (`Ehos.Authority.contains?/2`), so whatever lists environments in one
  application's name asks this too (#647).
  """
  @spec of_application?(Environment.t(), Ecto.UUID.t()) :: boolean()
  def of_application?(%Environment{application_id: owner}, application_id),
    do: owner in [nil, application_id]

  @doc "Lists every environment that is not removed, in the order of its name."
  @spec list_environments() :: [Environment.t()]
  def list_environments do
    Repo.all(from e in current(), order_by: e.name)
  end

  @doc """
  `list_environments/0` narrowed by `readable/2`: every environment for a person who holds a
  platform capability (D-82), none for one who holds none. Nothing is recorded, as a count records
  nothing.
  """
  @spec list_readable(Scope.t() | nil) :: [Environment.t()]
  def list_readable(scope), do: Repo.all(readable(scope, from(e in current(), order_by: e.name)))

  @doc "`list_environments/0`, each with the application that owns it when it is ephemeral (D-98)."
  @spec list_environments_with_applications() :: [Environment.t()]
  def list_environments_with_applications,
    do: Repo.all(from e in current(), order_by: e.name, preload: :application)

  @doc """
  `environments`, one or a list, with the application that owns each ephemeral one (D-98) and the
  template each was made from, as a page or the API shows them.
  """
  @spec with_application_and_template(Environment.t()) :: Environment.t()
  @spec with_application_and_template([Environment.t()]) :: [Environment.t()]
  def with_application_and_template(%Environment{} = environment) do
    # Matched, so the result is an environment and not the list Repo.preload/2 also returns.
    %Environment{} = Repo.preload(environment, [:application, :template])
  end

  def with_application_and_template([]), do: []

  def with_application_and_template([_ | _] = environments) do
    [_ | _] = Repo.preload(environments, [:application, :template])
  end

  @doc """
  What a person named for an environment, as a record of a decision keeps it: the environment's
  name when `given` is the id of one not removed, and `given` as it came otherwise
  (`Ehos.Applications.as_named/1`, #1689).
  """
  @spec as_named(term()) :: term()
  def as_named(given) when is_binary(given) and byte_size(given) == 36 do
    case get_environment(given) do
      %Environment{name: name} -> name
      nil -> given
    end
  end

  def as_named(given), do: given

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

  @doc """
  The ids among `ids` of environments that are not removed. It asks nothing of who calls it, so a
  caller passes only ids of environments the person was already shown.
  """
  @spec current_ids([Ecto.UUID.t()]) :: MapSet.t(Ecto.UUID.t())
  def current_ids([]), do: MapSet.new()

  def current_ids(ids) when is_list(ids),
    do: MapSet.new(Repo.all(from e in current(), where: e.id in ^ids, select: e.id))

  @doc "Gets the environment with this name, or nil when there is none or it is removed."
  @spec get_environment_by_name(String.t()) :: Environment.t() | nil
  def get_environment_by_name(name) when is_binary(name) do
    Repo.get_by(current(), name: name)
  end
end
