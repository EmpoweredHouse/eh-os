defmodule Ehos.Operator.DeploymentController.Data do
  @moduledoc """
  Applies a deployment's data binding (D-54), which `Ehos.Operator.DeploymentController` reports
  as `DataReady`: the schema's roles checked to be this binding's, each role's password and its
  copy, the two `DatabaseRole`s, the schema in the resource's `apps` `Database`, the instance's
  managing role `ehos_sessions`, its password kept in OpenBao first (D-167), the rule to the
  instance, and the grants Job.
  """

  require Logger

  import Ehos.Operator.DeploymentController.Objects,
    only: [applied: 3, deleted: 6, each: 2, describe: 1]

  alias Ehos.Operator.{Binding, Environment, Kube}
  alias Ehos.Operator.DeploymentController.{Jobs, Objects, Sessions}

  @data Binding.data_namespace()
  # On a password's copy until the Secret in ehos-data is known to hold the same password.
  @pending "ehos.empowered.house/pending"

  @doc """
  Provisions `binding`'s data, and answers the grants Job that succeeded. `granted` is the one the
  deployment's status keeps.

  Once the grants for this binding and image have succeeded, a pass checks what the operator made
  and writes nothing it wrote before, and runs no Job again.
  """
  @spec provision(K8s.Conn.t(), Binding.t(), Environment.t(), String.t() | nil) ::
          {:ok, String.t()} | Objects.error()
  def provision(conn, binding, settings, granted) do
    job = Binding.job_name(binding, settings)
    granted? = granted == job

    with :ok <- owned(conn, binding),
         {:ok, instance} <- supported(conn, binding),
         :ok <- passwords(conn, binding),
         :ok <- roles(conn, binding, settings),
         :ok <- schema(conn, binding),
         :ok <- sessions(conn, binding, instance),
         :ok <- applied(conn, Binding.network_policy(binding), "NetworkPolicyNotApplied") do
      if granted?, do: {:ok, job}, else: grant(conn, binding, settings, granted, instance)
    end
  end

  defp grant(conn, binding, settings, granted, instance) do
    with :ok <- created_by_cloudnativepg(conn, binding),
         :ok <- let_go(conn, binding, instance),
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

    case Kube.current().get(conn, "postgresql.cnpg.io/v1", "DatabaseRole", @data, name) do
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

    case Kube.current().get(conn, "postgresql.cnpg.io/v1", "Database", @data, name) do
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

  # D-55: a password is written once into ehos-data, which the operator may not read, and its copy
  # into the environment, which it may. The copy is the one it knows the password by: without it,
  # a new password replaces both.
  defp passwords(conn, binding) do
    each([:owner, :app], &password(conn, binding, &1))
  end

  defp password(conn, binding, role) do
    namespace = Binding.namespace(binding)
    name = Binding.secret_name(binding, role)

    case Kube.current().get(conn, "v1", "Secret", namespace, name) do
      {:ok, copy} ->
        copy_found(conn, binding, role, copy)

      {:error, :not_found} ->
        replaced(conn, binding, role, Binding.new_password())

      {:error, reason} ->
        {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
    end
  end

  defp copy_found(conn, binding, role, copy) do
    with {:ok, password} <- known(copy), do: found(conn, binding, role, copy, password)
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
      else: written(conn, binding, role, copy, password)
  end

  # The copy is there and confirmed: the Secret in ehos-data holds its password, unless someone
  # deleted it, and a create that finds the name taken says so without reading it.
  defp written(conn, binding, role, copy, password) do
    case Kube.current().create(conn, Binding.password(binding, role, password, @data)) do
      result when result in [:ok, {:error, :already_exists}] ->
        connection(conn, binding, role, copy, password)

      {:error, reason} ->
        {:error, "PasswordNotWritten", describe(reason)}
    end
  end

  # D-56: the copy holds the role's connection, which the workload is given as DATABASE_URL. A copy
  # made before it did, or holding another, is given the one its password makes.
  defp connection(conn, binding, role, %{"metadata" => %{"name" => name}} = copy, password) do
    uri = Base.encode64(Binding.uri(binding, role, password))

    if get_in(copy, ["data", "uri"]) == uri do
      :ok
    else
      case Kube.current().merge(conn, copy, %{"data" => %{"uri" => uri}}) do
        :ok -> :ok
        {:error, reason} -> {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
      end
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
    case Kube.current().create(conn, copy) do
      :ok ->
        :ok

      {:error, :already_exists} ->
        {:error, "PasswordNotWritten", "#{name} is being written by another pass."}

      {:error, reason} ->
        {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
    end
  end

  defp read_back(conn, namespace, name) do
    case Kube.current().get(conn, "v1", "Secret", namespace, name) do
      {:ok, copy} -> {:ok, copy}
      {:error, reason} -> {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
    end
  end

  # A pending copy's password may not be the one ehos-data holds: a pass stopped, or a call timed
  # out, between writing the copy and writing ehos-data. Whatever ehos-data holds is replaced with
  # the copy's password, and only then is the copy confirmed. A pass that stops on the way leaves
  # it pending for the next, which writes the same password again, never a new one.
  defp confirmed(conn, binding, role, %{"metadata" => %{"name" => name}} = copy, password) do
    confirmation = %{
      "metadata" => %{"annotations" => %{@pending => nil}},
      "data" => %{"uri" => Base.encode64(Binding.uri(binding, role, password))}
    }

    with :ok <- deleted(conn, "v1", "Secret", @data, name, "PasswordNotWritten"),
         :ok <- created(conn, Binding.password(binding, role, password, @data)) do
      copy_confirmed(conn, copy, confirmation)
    end
  end

  defp copy_confirmed(conn, %{"metadata" => %{"name" => name}} = copy, confirmation) do
    case Kube.current().merge(conn, copy, confirmation) do
      :ok -> :ok
      {:error, reason} -> {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
    end
  end

  defp created(conn, manifest) do
    case Kube.current().create(conn, manifest) do
      :ok ->
        :ok

      {:error, reason} ->
        {:error, "PasswordNotWritten", "#{manifest["metadata"]["name"]}: #{describe(reason)}"}
    end
  end

  # D-149: the instance runs PostgreSQL 16 or later, as CloudNativePG reports it, before the roles
  # are written: before 16, pg_use_reserved_connections is not there, and a role that may make
  # roles may grant itself any but the superuser, the server's programs and files among them.
  defp supported(conn, binding) do
    name = binding.resource

    case Kube.current().get(conn, "postgresql.cnpg.io/v1", "Cluster", @data, name) do
      {:ok,
       %{
         "metadata" => %{"uid" => uid},
         "status" => %{"pgDataImageInfo" => %{"majorVersion" => version}}
       }}
      when is_integer(version) and version >= 16 and is_binary(uid) ->
        {:ok, uid}

      {:ok, %{"status" => %{"pgDataImageInfo" => %{"majorVersion" => version}}}}
      when is_integer(version) ->
        {:error, "InstanceUnsupported",
         "The instance #{name} runs PostgreSQL #{version}; EHOS needs 16 or later (D-149)."}

      {:ok, _cluster} ->
        {:error, "Provisioning",
         "CloudNativePG has not reported the instance #{name}'s PostgreSQL version yet."}

      {:error, :not_found} ->
        {:error, "Provisioning", "The instance #{name} is not there."}

      {:error, reason} ->
        {:error, "Provisioning", "The instance #{name}: #{describe(reason)}"}
    end
  end

  # D-116, D-150: the instance's managing role, which the grants Job grants to, so it is there
  # before the Job runs. CloudNativePG makes it from its object, once: it would revoke, at each
  # reconcile, the memberships the role gets in the roles it makes. So once it is applied, the
  # instance's apps Database is marked with the instance's Cluster's uid, and only then the object
  # deleted, the role kept. A pass on a marked instance deletes an object a stopped or concurrent
  # pass left, and writes nothing else; a mark of an earlier Cluster of that name, whose role went
  # with it, counts for nothing. Its password is written once, and only here: a create that finds
  # it there keeps it, since the operator may not read it.
  defp sessions(conn, binding, instance) do
    with {:ok, database} <- apps_database(conn, binding) do
      cond do
        sessions_made?(database, instance) -> let_go_of_object(conn, binding)
        sessions_applied?(conn, binding) -> marked(conn, binding, database, instance)
        true -> sessions_written(conn, binding)
      end
    end
  end

  # D-167: the password is kept in OpenBao first (`Sessions.password/1`), and the Secret made from
  # what OpenBao kept.
  defp sessions_written(conn, binding) do
    with {:ok, password, kept} <- Sessions.password(binding),
         :ok <- sessions_secret(conn, binding, password, kept) do
      applied(conn, Binding.sessions_role(binding.resource), "RoleNotApplied")
    end
  end

  # A Secret made by an earlier pass that OpenBao refused, or by a version before D-167, holds
  # another password than the one this pass has just kept: OpenBao's connection will be refused
  # until the installation's administrator copies the Secret's.
  defp sessions_secret(conn, binding, password, kept) do
    secret = Binding.sessions_password(binding.resource, password)

    case Kube.current().create(conn, secret) do
      :ok ->
        :ok

      {:error, :already_exists} when kept == :now ->
        Logger.warning(
          "#{secret["metadata"]["name"]} was there before OpenBao kept a password for it: " <>
            "OpenBao may hold another, which the installation's administrator replaces (D-167)."
        )

        :ok

      {:error, :already_exists} ->
        :ok

      {:error, reason} ->
        {:error, "PasswordNotWritten", "#{secret["metadata"]["name"]}: #{describe(reason)}"}
    end
  end

  defp sessions_made?(database, instance),
    do: get_in(database, ["metadata", "annotations", Binding.sessions_mark()]) == instance

  defp apps_database(conn, binding) do
    name = Binding.database_name(binding.resource)

    case Kube.current().get(conn, "postgresql.cnpg.io/v1", "Database", @data, name) do
      {:ok, database} -> {:ok, database}
      {:error, reason} -> {:error, "SchemaNotAdded", "#{name}: #{describe(reason)}"}
    end
  end

  # The grants wait for the mark. Another binding's pass may have made the object again after this
  # one's was let go, between this pass's `sessions/3` and here: it goes too.
  defp let_go(conn, binding, instance) do
    with {:ok, database} <- apps_database(conn, binding) do
      if sessions_made?(database, instance),
        do: let_go_of_object(conn, binding),
        else: {:error, "Provisioning", "CloudNativePG has not made the role ehos_sessions yet."}
    end
  end

  defp sessions_applied?(conn, binding) do
    conn
    |> Kube.current().get(
      "postgresql.cnpg.io/v1",
      "DatabaseRole",
      @data,
      Binding.sessions_object_name(binding.resource)
    )
    |> current?(&(&1["applied"] == true))
  end

  defp marked(conn, binding, database, instance) do
    changes = %{"metadata" => %{"annotations" => %{Binding.sessions_mark() => instance}}}

    case Kube.current().merge(conn, database, changes) do
      :ok ->
        let_go_of_object(conn, binding)

      {:error, reason} ->
        {:error, "RoleNotApplied",
         "#{database["metadata"]["name"]}, marking ehos_sessions made: #{describe(reason)}"}
    end
  end

  # Read first, so a pass on a marked instance writes nothing.
  defp let_go_of_object(conn, binding) do
    name = Binding.sessions_object_name(binding.resource)

    case Kube.current().get(conn, "postgresql.cnpg.io/v1", "DatabaseRole", @data, name) do
      {:ok, _object} ->
        deleted(conn, "postgresql.cnpg.io/v1", "DatabaseRole", @data, name, "RoleNotApplied")

      {:error, :not_found} ->
        :ok

      {:error, reason} ->
        {:error, "RoleNotApplied", "#{name}: #{describe(reason)}"}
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

    case Kube.current().get(conn, "postgresql.cnpg.io/v1", "Database", @data, name) do
      {:error, :not_found} ->
        schema_written(
          Kube.current().create(conn, Binding.database(binding.resource, [entry(binding)]))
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
          Kube.current().merge(conn, database, %{"spec" => %{"schemas" => schemas ++ [entry]}})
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

  # The grants need both roles and the schema to exist, and the managing role, which `let_go/3`
  # waits for. A role's status is its own, and counts only for the object's current generation.
  # The Database's is every binding's: CloudNativePG does not advance its observed generation while
  # any one schema fails, so the binding's own schema's entry is what counts, and one broken binding
  # does not hold up the others.
  defp created_by_cloudnativepg(conn, binding) do
    roles_applied? =
      [:owner, :app]
      |> Enum.map(&Binding.role_object_name(binding, &1))
      |> Enum.all?(fn name ->
        conn
        |> Kube.current().get("postgresql.cnpg.io/v1", "DatabaseRole", @data, name)
        |> current?(&(&1["applied"] == true))
      end)

    schema_applied? =
      conn
      |> Kube.current().get(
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

    case Kube.current().get(conn, "batch/v1", "Job", namespace, name) do
      {:error, :not_found} -> started(Kube.current().create(conn, job), name)
      {:ok, found} -> job_state(conn, binding, found, name, granted)
      {:error, reason} -> {:error, "GrantsNotStarted", describe(reason)}
    end
  end

  defp started(result, name) when result in [:ok, {:error, :already_exists}],
    do: {:error, "Granting", "The grants Job #{name} is starting."}

  defp started({:error, reason}, _name), do: {:error, "GrantsNotStarted", describe(reason)}

  defp job_state(conn, binding, job, name, granted) do
    status = job["status"] || %{}

    cond do
      (status["succeeded"] || 0) > 0 -> {:ok, name}
      Jobs.failed?(status) and is_nil(granted) -> retried(conn, binding, name)
      Jobs.failed?(status) -> kept(name, status)
      true -> Jobs.running(conn, job, {"Granting", "GrantsUnschedulable", "grants"})
    end
  end

  # A binding whose grants once succeeded logs in with its passwords: a Job that fails now, after
  # an upgrade of EHOS's image for instance, is kept with its logs, and the passwords with it. Its
  # TTL removes it in an hour, and the next pass runs it again.
  # One that ran out of its deadline may never have run (#892): its logs may be empty, and the
  # namespace's events say whether the scheduler placed its pod.
  defp kept(name, status) do
    why =
      if deadline_exceeded?(status),
        do:
          "did not finish within its deadline; its pod may never have been scheduled, as the " <>
            "namespace's events say",
        else: "failed; its logs say why"

    {:error, "GrantsFailed",
     "The grants Job #{name} #{why}. It runs again once its TTL removes it."}
  end

  defp deadline_exceeded?(status) do
    Enum.any?(
      status["conditions"] || [],
      &(&1["type"] == "Failed" and &1["status"] == "True" and &1["reason"] == "DeadlineExceeded")
    )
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
end
