defmodule Ehos.Operator.DeploymentController.Data.CloudNativePG do
  @moduledoc """
  Provides a deployment's data on an instance CloudNativePG runs in `ehos-data` (D-54): the
  schema's roles checked to be this binding's by their `DatabaseRole`s, each role's password and
  its copy, the `DatabaseRole`s of the two roles and the two groups, the schema in the resource's
  `apps` `Database`, the rule to the instance, and the grants Job.
  """

  @behaviour Ehos.Operator.DeploymentController.Data

  import Ehos.Operator.DeploymentController.Objects, only: [applied: 3, each: 2, describe: 1]

  alias Ehos.Operator.{Binding, Environment, Kube}
  alias Ehos.Operator.DeploymentController.Data.{GrantsRun, Passwords}

  @data Binding.data_namespace()

  @impl true
  def provision(conn, binding, settings, granted) do
    with :ok <- owned(conn, binding),
         {:ok, instance_uid} <- supported(conn, binding),
         {:ok, _copies} <- Passwords.written(conn, binding, settings),
         :ok <- roles(conn, binding, settings),
         :ok <- schema(conn, binding),
         :ok <-
           applied(conn, Binding.network_policy(binding, settings), "NetworkPolicyNotApplied") do
      job = Binding.job_name(binding, settings, instance_uid)

      if granted == job,
        do: {:ok, job},
        else: grant(conn, binding, settings, instance_uid, granted)
    end
  end

  defp grant(conn, binding, settings, instance_uid, granted) do
    with :ok <- created_by_cloudnativepg(conn, binding),
         do:
           GrantsRun.run(
             conn,
             binding,
             Binding.grants_job(binding, settings, instance_uid),
             granted
           )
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

  # D-149: the instance runs PostgreSQL 16 or later, as CloudNativePG reports it, before the roles
  # are written: before 16, pg_use_reserved_connections is not there, and a role that may make
  # roles may grant itself any but the superuser, the server's programs and files among them.
  # Answers the Cluster's uid, which the grants Job's name carries: an instance made again under
  # its name has another, and no grants (#1536).
  defp supported(conn, binding) do
    name = binding.resource

    case Kube.current().get(conn, "postgresql.cnpg.io/v1", "Cluster", @data, name) do
      {:ok,
       %{
         "metadata" => %{"uid" => uid},
         "status" => %{"pgDataImageInfo" => %{"majorVersion" => version}}
       }}
      when is_binary(uid) and is_integer(version) and version >= 16 ->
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

  defp roles(conn, binding, settings) do
    manifests =
      Enum.map([:owner, :app], &Binding.database_role(binding, &1, settings)) ++
        Enum.map(Binding.groups(), &Binding.group_role(binding, &1))

    each(manifests, &applied(conn, &1, "RoleNotApplied"))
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

  # The grants need both roles, both groups and the schema to exist. A role's status is its own,
  # and counts only for the object's current generation. The Database's is every binding's: CloudNativePG
  # does not advance its observed generation while any one schema fails, so the binding's own
  # schema's entry is what counts, and one broken binding does not hold up the others.
  defp created_by_cloudnativepg(conn, binding) do
    roles_applied? =
      ([:owner, :app] ++ Binding.groups())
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
        {:error, "Provisioning",
         "CloudNativePG has not applied the roles, the groups and the schema yet."}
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
end
