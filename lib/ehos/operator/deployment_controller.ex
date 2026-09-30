defmodule Ehos.Operator.DeploymentController do
  @moduledoc """
  Realises the data binding of `EhosDeployment` objects (D-54, D-55). Step 6 of Stage 5 adds the
  workload.

  For a deployment whose `spec.data` names a resource and a schema, it first checks that the
  schema's roles, if they exist, are this application's in this environment (`RoleTaken`
  otherwise), and that a schema without them is not one kept from an earlier binding
  (`SchemaLeft`), then makes what `Ehos.Operator.Binding` lists, in this order:

    1. each role's password: its copy in the environment's namespace first, which it reads to
       know the password again, marked pending until the Secret in `ehos-data`, which it never
       reads, is written with the same password;
    2. the two `DatabaseRole`s;
    3. the schema, as an entry of the resource's `apps` `Database`, which it adds to and never
       removes from;
    4. the rule that lets the application's pods reach the instance;
    5. once CloudNativePG reports the roles applied for their current generation, and the schema
       applied, the grants Job.

  It reports the condition `DataReady`: `True` once the grants Job has succeeded, or for a
  deployment that needs no database; `False` with the step it stopped at otherwise. Periodic
  reconciliation, every 30 seconds, tries again. The status keeps the grants Job that succeeded,
  `grantsJob`, so a later pass writes no password and runs no Job again, and the Job may go with
  its TTL. A Job that failed is removed with the passwords' copies, which is the one cause the
  operator can remove, since it cannot read the passwords in `ehos-data`: the next pass writes new
  ones in both places and runs it again.

  A deployment carries the operator's finalizer. When it is deleted, the operator removes what it
  made in the environment's namespace, the network rules, the grants Jobs and the passwords' copies
  that carry the binding's labels, whatever their names, and those it names, whatever their labels.
  It keeps what holds data in `ehos-data`: the roles, their passwords and the schema are kept, as
  their objects' reclaim policies say (D-54). Deploying the application there again writes new
  passwords, which CloudNativePG reloads.
  """

  use Bonny.ControllerV2

  require Logger

  alias Bonny.Axn
  alias Ehos.Operator.{Binding, Condition, Environment, Kube}

  @finalizer "ehos.empowered.house/deployment"
  @data Binding.data_namespace()
  # On a password's copy until the Secret in ehos-data is known to hold the same password.
  @pending "ehos.empowered.house/pending"
  # What the operator makes for a binding in the environment's namespace, removed with it.
  @made [{"networking.k8s.io/v1", "NetworkPolicy"}, {"batch/v1", "Job"}, {"v1", "Secret"}]

  step(:finalize)
  step(Bonny.Pluggable.SkipObservedGenerations)
  step(:handle_event)

  @doc "The finalizer every `EhosDeployment` carries while the operator holds what it made."
  @spec finalizer() :: String.t()
  def finalizer, do: @finalizer

  @doc false
  @spec finalize(Axn.t(), keyword()) :: Axn.t()
  def finalize(%Axn{action: action, resource: %{"metadata" => metadata}} = axn, _opts)
      when action in [:add, :modify, :reconcile] and is_map_key(metadata, "deletionTimestamp") do
    if @finalizer in List.wrap(metadata["finalizers"]) do
      axn |> remove() |> Pluggable.Token.halt()
    else
      Pluggable.Token.halt(axn)
    end
  end

  def finalize(axn, _opts), do: axn

  @doc false
  @spec handle_event(Axn.t(), keyword()) :: Axn.t()
  def handle_event(%Axn{action: action} = axn, _opts)
      when action in [:add, :modify, :reconcile] do
    result =
      with {:ok, axn} <- hold(axn),
           {:ok, binding} <- data_binding(axn.resource),
           {:ok, settings} <- settings(),
           {:ok, job} <- provision(axn.conn, binding, settings, granted(axn.resource)) do
        {:ok, granted(axn, job), "Provisioned",
         "The schema, its two roles and their grants are in place."}
      else
        :none ->
          {:ok, axn, "NoDatabase", "The deployment needs no database."}

        {:error, reason, message} ->
          {:error, axn, reason, message}
      end

    case result do
      {:ok, axn, reason, message} ->
        axn |> ready("True", reason, message) |> announce(action)

      {:error, axn, reason, message} ->
        Logger.info("Deployment #{axn.resource["metadata"]["name"]}: #{reason}: #{message}")

        axn
        |> ready("False", reason, message)
        |> announce(action, reason: reason, message: message)
    end
  end

  def handle_event(%Axn{action: :delete} = axn, _opts), do: axn

  defp hold(%Axn{resource: resource} = axn) do
    finalizers = List.wrap(resource["metadata"]["finalizers"])

    if @finalizer in finalizers do
      {:ok, axn}
    else
      case Kube.impl().put_finalizers(axn.conn, resource, [@finalizer | finalizers]) do
        :ok -> {:ok, put_in(axn.resource["metadata"]["finalizers"], [@finalizer | finalizers])}
        {:error, reason} -> {:error, "FinalizerNotAdded", describe(reason)}
      end
    end
  end

  # `hold/1` has run first, so a deployment with no database still carries the finalizer.
  defp data_binding(resource) do
    case Binding.from_deployment(resource) do
      {:ok, binding} -> {:ok, binding}
      :none -> :none
      {:error, message} -> {:error, "InvalidBinding", message}
    end
  end

  defp settings do
    case Keyword.fetch(Application.get_env(:ehos, Ehos.Operator, []), :environment) do
      {:ok, %Environment{} = settings} -> {:ok, settings}
      _none -> {:error, "NotConfigured", "The operator has no settings for bindings."}
    end
  end

  # The grants Job that last succeeded, which the status keeps once the Job is gone (its TTL).
  defp granted(%{"status" => %{"grantsJob" => job}}) when is_binary(job), do: job
  defp granted(_resource), do: nil

  defp granted(axn, job), do: Axn.update_status(axn, &Map.put(&1, "grantsJob", job))

  # Once the grants for this binding and image have succeeded, a pass checks what the operator
  # made and writes nothing it wrote before, and runs no Job again.
  defp provision(conn, binding, settings, granted) do
    job = Binding.job_name(binding, settings)
    granted? = granted == job

    with :ok <- environment(conn, binding),
         :ok <- owned(conn, binding),
         :ok <- passwords(conn, binding),
         :ok <- roles(conn, binding, settings),
         :ok <- schema(conn, binding),
         :ok <- applied(conn, Binding.network_policy(binding), "NetworkPolicyNotApplied") do
      if granted?, do: {:ok, job}, else: grant(conn, binding, settings, granted)
    end
  end

  defp grant(conn, binding, settings, granted) do
    with :ok <- created_by_cloudnativepg(conn, binding),
         do: grants(conn, binding, settings, granted)
  end

  # D-55: the roles of this schema are this binding's, or nobody's yet. A deployment naming
  # another's schema, which the definition and the governance plane already refuse, would
  # otherwise replace its password. Both roles' objects are read: either one labelled for another
  # binding refuses it, and one labelled for this binding makes the schema this binding's.
  defp owned(conn, binding) do
    with {:ok, owner} <- role_object(conn, binding, :owner),
         {:ok, app} <- role_object(conn, binding, :app) do
      if owner == :none and app == :none, do: unclaimed(conn, binding), else: :ok
    end
  end

  defp role_object(conn, binding, role) do
    name = Binding.role_object_name(binding, role)

    case Kube.impl().get(conn, "postgresql.cnpg.io/v1", "DatabaseRole", @data, name) do
      {:ok, %{"metadata" => metadata}} ->
        labels = metadata["labels"] || %{}

        if labels[Binding.application_label()] == binding.application and
             labels[Environment.environment_label()] == binding.environment,
           do: {:ok, :ours},
           else: {:error, "RoleTaken", "The roles of #{binding.schema} are another binding's."}

      {:error, :not_found} ->
        {:ok, :none}

      {:error, reason} ->
        {:error, "RoleNotApplied", describe(reason)}
    end
  end

  # Neither role has an object, so no binding holds the schema now. The roles, their passwords in
  # ehos-data and the schema are kept when their objects go (D-54), and the schema is added only
  # once both roles' objects exist: a schema in the apps Database here is a binding's retained
  # data, whose roles CloudNativePG would take over with this binding's passwords. The operator
  # cannot read PostgreSQL, and CloudNativePG reports only the roles it has objects for, so the
  # schema is what it can see.
  defp unclaimed(conn, binding) do
    name = Binding.database_name(binding.resource)

    case Kube.impl().get(conn, "postgresql.cnpg.io/v1", "Database", @data, name) do
      {:ok, database} ->
        database |> get_in(["spec", "schemas"]) |> List.wrap() |> left(binding, name)

      {:error, :not_found} ->
        :ok

      {:error, reason} ->
        {:error, "SchemaNotAdded", describe(reason)}
    end
  end

  defp left(schemas, binding, database) do
    owner = entry(binding)["owner"]

    case Enum.find(schemas, &(&1["name"] == binding.schema)) do
      nil ->
        :ok

      %{"owner" => ^owner} ->
        {:error, "SchemaLeft",
         "The schema #{binding.schema} is in #{database} without its roles' objects: its data " <>
           "was kept from a binding whose DatabaseRoles are gone. A person restores them, " <>
           "labelled for their binding, before it is provisioned again."}

      _another_owner ->
        {:error, "SchemaTaken", "The schema #{binding.schema} is owned by another role."}
    end
  end

  # The environment's namespace is the operator's, and not being deleted.
  defp environment(conn, binding) do
    namespace = Binding.namespace(binding)

    case Kube.impl().get(conn, "v1", "Namespace", nil, namespace) do
      {:ok, existing} ->
        cond do
          not Environment.ours?(existing, binding.environment) ->
            {:error, "EnvironmentNotReady",
             "The namespace #{namespace} is not the environment's."}

          is_map_key(existing["metadata"], "deletionTimestamp") ->
            {:error, "EnvironmentNotReady", "The namespace #{namespace} is being deleted."}

          true ->
            :ok
        end

      {:error, :not_found} ->
        {:error, "EnvironmentNotReady",
         "The environment's namespace #{namespace} is not made yet."}

      {:error, reason} ->
        {:error, "EnvironmentNotReady", describe(reason)}
    end
  end

  # D-55: a password is written once into ehos-data, which the operator may not read, and its copy
  # into the environment, which it may. The copy is the one it knows the password by: without it,
  # a new password replaces both.
  defp passwords(conn, binding) do
    each([:owner, :app], &password(conn, binding, &1))
  end

  defp password(conn, binding, role) do
    namespace = Binding.namespace(binding)
    name = Binding.secret_name(binding, role)

    case Kube.impl().get(conn, "v1", "Secret", namespace, name) do
      {:ok, copy} ->
        with {:ok, password} <- known(copy), do: found(conn, binding, role, copy, password)

      {:error, :not_found} ->
        replaced(conn, binding, role, Binding.new_password())

      {:error, reason} ->
        {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
    end
  end

  # Anyone who writes in the environment writes the copy: only a password the operator could have
  # made is taken, and never said, since it goes on into ehos-data and into a request's body.
  defp known(%{"data" => %{"password" => encoded}}) do
    case Base.decode64(encoded) do
      {:ok, password} ->
        if password =~ ~r/\A[A-Za-z0-9_-]{43}\z/,
          do: {:ok, password},
          else:
            {:error, "PasswordNotWritten",
             "A password's copy holds no password the operator made."}

      :error ->
        {:error, "PasswordNotWritten", "A password's copy is not base64."}
    end
  end

  defp known(_copy), do: {:error, "PasswordNotWritten", "A password's copy holds no password."}

  defp found(conn, binding, role, copy, password) do
    if get_in(copy, ["metadata", "annotations", @pending]) == "true",
      do: confirmed(conn, binding, role, copy, password),
      else: written(conn, binding, role, password)
  end

  # The copy is there and confirmed: the Secret in ehos-data holds its password, unless someone
  # deleted it, and a create that finds the name taken says so without reading it.
  defp written(conn, binding, role, password) do
    case Kube.impl().create(conn, Binding.password(binding, role, password, @data)) do
      result when result in [:ok, {:error, :already_exists}] -> :ok
      {:error, reason} -> {:error, "PasswordNotWritten", describe(reason)}
    end
  end

  # The copy first, marked pending, then what it holds once read back: a pass whose create finds the
  # copy made by another stops before ehos-data, and one that reads back a copy another pass made
  # since writes that copy's password, never its own, so ehos-data is only ever written from a copy.
  defp replaced(conn, binding, role, password) do
    namespace = Binding.namespace(binding)
    name = Binding.secret_name(binding, role)

    copy =
      binding
      |> Binding.password(role, password, namespace)
      |> put_in(["metadata", "annotations"], %{@pending => "true"})

    with :ok <- copied(conn, copy),
         {:ok, copy} <- read_back(conn, namespace, name),
         {:ok, password} <- known(copy) do
      found(conn, binding, role, copy, password)
    end
  end

  defp copied(conn, %{"metadata" => %{"name" => name}} = copy) do
    case Kube.impl().create(conn, copy) do
      :ok ->
        :ok

      {:error, :already_exists} ->
        {:error, "PasswordNotWritten", "#{name} is being written by another pass."}

      {:error, reason} ->
        {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
    end
  end

  defp read_back(conn, namespace, name) do
    case Kube.impl().get(conn, "v1", "Secret", namespace, name) do
      {:ok, copy} -> {:ok, copy}
      {:error, reason} -> {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
    end
  end

  # A pending copy's password may not be the one ehos-data holds: a pass stopped, or a call timed
  # out, between writing the copy and writing ehos-data. Whatever ehos-data holds is replaced with
  # the copy's password, and only then is the copy confirmed. A pass that stops on the way leaves
  # it pending for the next, which writes the same password again, never a new one.
  defp confirmed(conn, binding, role, %{"metadata" => %{"name" => name}} = copy, password) do
    with :ok <- deleted(conn, "v1", "Secret", @data, name, "PasswordNotWritten"),
         :ok <- created(conn, Binding.password(binding, role, password, @data)) do
      case Kube.impl().merge(conn, copy, %{"metadata" => %{"annotations" => %{@pending => nil}}}) do
        :ok -> :ok
        {:error, reason} -> {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
      end
    end
  end

  defp created(conn, manifest) do
    case Kube.impl().create(conn, manifest) do
      :ok ->
        :ok

      {:error, reason} ->
        {:error, "PasswordNotWritten", "#{manifest["metadata"]["name"]}: #{describe(reason)}"}
    end
  end

  defp roles(conn, binding, settings) do
    each(
      [:owner, :app],
      &applied(conn, Binding.database_role(binding, &1, settings), "RoleNotApplied")
    )
  end

  # D-54: the schema is added to the resource's apps Database, whose other entries are other
  # bindings': it is read, and written back with its version, so no entry is lost to a race.
  defp schema(conn, binding) do
    name = Binding.database_name(binding.resource)

    case Kube.impl().get(conn, "postgresql.cnpg.io/v1", "Database", @data, name) do
      {:error, :not_found} ->
        schema_written(
          Kube.impl().create(conn, Binding.database(binding.resource, [entry(binding)]))
        )

      {:ok, database} ->
        add_schema(conn, database, binding)

      {:error, reason} ->
        {:error, "SchemaNotAdded", describe(reason)}
    end
  end

  defp add_schema(conn, database, binding) do
    schemas = get_in(database, ["spec", "schemas"]) || []
    entry = entry(binding)
    owner = entry["owner"]

    case Enum.find(schemas, &(&1["name"] == binding.schema)) do
      nil ->
        schema_written(
          Kube.impl().merge(conn, database, %{"spec" => %{"schemas" => schemas ++ [entry]}})
        )

      %{"owner" => ^owner} ->
        :ok

      _another_owner ->
        {:error, "SchemaTaken", "The schema #{binding.schema} is owned by another role."}
    end
  end

  defp entry(binding), do: Binding.schema_entry(binding)

  defp schema_written(:ok), do: :ok
  defp schema_written({:error, reason}), do: {:error, "SchemaNotAdded", describe(reason)}

  # The grants need both roles and the schema to exist. A role's status is its own, and counts only
  # for the object's current generation. The Database's is every binding's: CloudNativePG does not
  # advance its observed generation while any one schema fails, so the binding's own schema's
  # entry is what counts, and one broken binding does not hold up the others.
  defp created_by_cloudnativepg(conn, binding) do
    roles_applied? =
      Enum.all?([:owner, :app], fn role ->
        name = Binding.role_object_name(binding, role)

        conn
        |> Kube.impl().get("postgresql.cnpg.io/v1", "DatabaseRole", @data, name)
        |> current?(&(&1["applied"] == true))
      end)

    schema_applied? =
      conn
      |> Kube.impl().get(
        "postgresql.cnpg.io/v1",
        "Database",
        @data,
        Binding.database_name(binding.resource)
      )
      |> schema_applied?(binding.schema)

    if roles_applied? and schema_applied?,
      do: :ok,
      else:
        {:error, "Provisioning", "CloudNativePG has not applied the roles and the schema yet."}
  end

  defp current?({:ok, %{"metadata" => metadata, "status" => status}}, applied?)
       when is_map(status) do
    status["observedGeneration"] == metadata["generation"] and applied?.(status)
  end

  defp current?(_not_yet, _applied?), do: false

  defp schema_applied?({:ok, %{"status" => %{"schemas" => schemas}}}, schema)
       when is_list(schemas),
       do: Enum.any?(schemas, &(&1["name"] == schema and &1["applied"] == true))

  defp schema_applied?(_not_yet, _schema), do: false

  defp grants(conn, binding, settings, granted) do
    namespace = Binding.namespace(binding)
    job = Binding.grants_job(binding, settings)
    name = job["metadata"]["name"]

    case Kube.impl().get(conn, "batch/v1", "Job", namespace, name) do
      {:error, :not_found} -> started(Kube.impl().create(conn, job), name)
      {:ok, found} -> job_state(conn, binding, found["status"] || %{}, name, granted)
      {:error, reason} -> {:error, "GrantsNotStarted", describe(reason)}
    end
  end

  defp started(result, name) when result in [:ok, {:error, :already_exists}],
    do: {:error, "Granting", "The grants Job #{name} is starting."}

  defp started({:error, reason}, _name), do: {:error, "GrantsNotStarted", describe(reason)}

  defp job_state(conn, binding, status, name, granted) do
    cond do
      (status["succeeded"] || 0) > 0 -> {:ok, name}
      failed?(status) and is_nil(granted) -> retried(conn, binding, name)
      failed?(status) -> kept(name)
      true -> {:error, "Granting", "The grants Job #{name} is running."}
    end
  end

  # A binding whose grants once succeeded logs in with its passwords: a Job that fails now, after
  # an upgrade of EHOS's image for instance, is kept with its logs, and the passwords with it. Its
  # TTL removes it in an hour, and the next pass runs it again.
  defp kept(name) do
    {:error, "GrantsFailed",
     "The grants Job #{name} failed; its logs say why. It runs again once its TTL removes it."}
  end

  # A binding that never logged in: its Job ran out of its retries and its deadline, and a password
  # the operator cannot check is the one cause it can remove. The Job and the copies go, so the
  # next pass writes new passwords into both places and runs the Job again, at most once per Job's
  # life, ten minutes. Nothing uses these passwords yet.
  defp retried(conn, binding, name) do
    namespace = Binding.namespace(binding)

    with :ok <- deleted(conn, "batch/v1", "Job", namespace, name, "GrantsFailed"),
         :ok <-
           deleted(
             conn,
             "v1",
             "Secret",
             namespace,
             Binding.secret_name(binding, :owner),
             "GrantsFailed"
           ),
         :ok <-
           deleted(
             conn,
             "v1",
             "Secret",
             namespace,
             Binding.secret_name(binding, :app),
             "GrantsFailed"
           ) do
      {:error, "GrantsFailed",
       "The grants Job #{name} failed before this binding was ever granted. It runs again " <>
         "with new passwords."}
    end
  end

  defp failed?(status) do
    Enum.any?(status["conditions"] || [], &(&1["type"] == "Failed" and &1["status"] == "True"))
  end

  defp applied(conn, manifest, reason) do
    case Kube.impl().apply(conn, manifest) do
      :ok ->
        :ok

      {:error, error} ->
        {:error, reason,
         "#{manifest["kind"]} #{manifest["metadata"]["name"]}: #{describe(error)}"}
    end
  end

  defp deleted(conn, api_version, kind, namespace, name, reason) do
    case Kube.impl().delete(conn, api_version, kind, namespace, name) do
      result when result in [:ok, {:error, :not_found}] -> :ok
      {:error, error} -> {:error, reason, "#{kind} #{name}: #{describe(error)}"}
    end
  end

  # What it made in the environment's namespace goes; what holds data in ehos-data stays (D-54).
  defp remove(%Axn{resource: resource, conn: conn} = axn) do
    result =
      case Binding.from_deployment(resource) do
        {:ok, binding} -> removed(conn, binding)
        _nothing_made -> :ok
      end

    case result do
      :ok ->
        release(axn)

      {:error, _reason, message} ->
        Logger.warning("Deployment #{resource["metadata"]["name"]}: #{message}")
        axn
    end
  end

  # Found by the binding's labels: a grants Job is named after the image that ran it, so one an
  # earlier version of EHOS made goes too, and so does anything a later version names otherwise.
  # And by the names it knows, whatever their labels: a password's copy someone relabelled would
  # otherwise outlive the deployment, and the rule letting pods reach the instance with it. The
  # operator's settings are not needed, so a deployment still goes when they fail.
  defp removed(conn, binding) do
    namespace = Binding.namespace(binding)
    labels = Binding.labels(binding)

    named = [
      {"networking.k8s.io/v1", "NetworkPolicy",
       Binding.network_policy(binding)["metadata"]["name"]},
      {"v1", "Secret", Binding.secret_name(binding, :owner)},
      {"v1", "Secret", Binding.secret_name(binding, :app)}
    ]

    with :ok <- each(@made, fn {api, kind} -> removed_all(conn, api, kind, namespace, labels) end) do
      each(named, fn {api, kind, name} ->
        deleted(conn, api, kind, namespace, name, "NotRemoved")
      end)
    end
  end

  defp removed_all(conn, api_version, kind, namespace, labels) do
    case Kube.impl().list(conn, api_version, kind, namespace, labels) do
      {:ok, objects} ->
        each(objects, fn %{"metadata" => %{"name" => name}} ->
          deleted(conn, api_version, kind, namespace, name, "NotRemoved")
        end)

      {:error, :not_found} ->
        :ok

      {:error, reason} ->
        {:error, "NotRemoved", "Listing #{kind} in #{namespace}: #{describe(reason)}"}
    end
  end

  # Runs `fun` on each item in turn, stopping at the first that does not answer :ok.
  defp each(items, fun) do
    Enum.reduce_while(items, :ok, fn item, :ok ->
      case fun.(item) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp release(%Axn{resource: resource} = axn) do
    finalizers = List.delete(List.wrap(resource["metadata"]["finalizers"]), @finalizer)

    case Kube.impl().put_finalizers(axn.conn, resource, finalizers) do
      result when result in [:ok, {:error, :not_found}] ->
        axn

      {:error, reason} ->
        Logger.warning(
          "Cannot remove the finalizer of #{resource["metadata"]["name"]}: #{describe(reason)}"
        )

        axn
    end
  end

  defp ready(axn, status, reason, message) do
    condition = %{
      "type" => "DataReady",
      "status" => status,
      "reason" => reason,
      "message" => message,
      "observedGeneration" => get_in(axn.resource, ["metadata", "generation"])
    }

    now = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

    Axn.update_status(axn, fn status ->
      Map.put(
        status,
        "conditions",
        Condition.put(Map.get(status, "conditions", []), condition, now)
      )
    end)
  end

  defp announce(axn, action, failure \\ nil)
  defp announce(axn, :reconcile, _failure), do: axn

  defp announce(axn, _action, nil),
    do:
      Axn.success_event(axn, reason: "Provisioned", message: "The deployment's data is in place.")

  defp announce(axn, _action, failure), do: Axn.failure_event(axn, failure)

  defp describe(reason), do: Ehos.Cluster.describe(reason)
end
