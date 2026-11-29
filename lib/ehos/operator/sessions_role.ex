defmodule Ehos.Operator.SessionsRole do
  @moduledoc """
  Disarms and drops `ehos_sessions`, the managing role EHOS 0.24.0 to 0.28.0 made on each instance
  it bound a schema on, which reaches every schema there (D-171). `Ehos.Operator.InstanceController`
  runs it for every `Cluster` in `ehos-data`, bound or not, when one is added and every 30 seconds.

  Each call takes the next step for one instance, and says what it waits for:

    1. It writes the role's `DatabaseRole` disarmed (`Ehos.Operator.Binding.sessions_role_disarmed/1`).
       CloudNativePG then takes the role's sign-in, its right to make roles, its memberships and
       its password, or makes it so where there was none.
    2. Once CloudNativePG has applied that, it waits until every deployment bound to a schema of the
       instance has run the grants Job of the operator's own image, which takes back what the role
       was granted there (`Ehos.Operator.Grants`).
    3. It marks the instance's `apps` `Database` with the `Cluster`'s uid, then deletes the object,
       and CloudNativePG drops the role. From then on it writes the object no more for that uid.
       A `Cluster` made again, or restored from a backup, has another uid, and is disarmed again.

  A schema kept from a removed deployment has no Job to run, and EHOS holds no superuser: there
  CloudNativePG cannot drop the role, its object stays with the role disarmed, and each call says
  so until the installation administrator runs the statement the guide gives.

  What it waits for is the annotation `Ehos.Operator.Binding.sessions_waits_mark/0` on the
  instance's `apps` `Database`, logged when it changes. An instance no binding reached has no
  such object: it makes one with no schema.

  A `Cluster` restored from a backup taken under 0.24.0 to 0.28.0 has the role, and grants to it
  that no Job runs again, since every deployment's grants Job is already this image's: the drop
  is refused there as for a kept schema, and the guide's statement ends it.
  """

  require Logger

  alias Ehos.Operator.{Binding, Environment, Kube}

  @data Binding.data_namespace()
  @cnpg "postgresql.cnpg.io/v1"

  @typedoc """
  Where an instance's managing role stands after a call; `:deleting` for a `Cluster` being
  deleted, which gets nothing.
  """
  @type result :: :dropped | :deleting | {:waits, String.t()} | {:error, String.t()}

  @doc """
  Takes the next step for `cluster`, a CloudNativePG `Cluster` in `ehos-data` as the API server
  returned it, with the operator's `settings`, and records on the instance's `apps` `Database`
  what it waits for, or that it waits for nothing.
  """
  @spec disarm(K8s.Conn.t(), map(), Environment.t() | nil) :: result()
  # A Cluster being deleted gets nothing more: what it wrote would outlive it, and an object of
  # a later Cluster of that name would find this one's status.
  def disarm(_conn, %{"metadata" => %{"deletionTimestamp" => _at}}, _settings), do: :deleting

  def disarm(conn, %{"metadata" => %{"name" => instance, "uid" => uid}}, settings) do
    result =
      with {:ok, database} <- apps_database(conn, instance),
           {:ok, role} <- role_object(conn, instance) do
        if annotation(database, Binding.sessions_dropped_mark()) == uid,
          do: dropping(conn, instance, role),
          else: disarming(conn, instance, uid, database, role, settings)
      end

    reported(conn, instance, result)
  end

  # The object was deleted for this uid: CloudNativePG drops the role, or says why it cannot.
  defp dropping(_conn, _instance, nil), do: :dropped

  defp dropping(_conn, _instance, %{"metadata" => %{"deletionTimestamp" => _at}} = role),
    do: {:waits, "CloudNativePG to drop ehos_sessions#{refusal(role)}"}

  defp dropping(conn, instance, _role), do: deleted(conn, instance)

  defp disarming(
         _conn,
         _instance,
         _uid,
         _database,
         %{"metadata" => %{"deletionTimestamp" => _}},
         _
       ),
       do: {:waits, "CloudNativePG to finish deleting an earlier object of ehos_sessions"}

  defp disarming(conn, instance, uid, database, role, settings) do
    cond do
      not disarmed?(role) -> written(conn, instance)
      not applied?(role) -> {:waits, "CloudNativePG to disarm ehos_sessions#{refusal(role)}"}
      true -> released(conn, instance, uid, database, settings)
    end
  end

  defp released(_conn, _instance, _uid, _database, nil),
    do: {:waits, "the operator's settings, which name the grants Job each deployment runs"}

  defp released(conn, instance, uid, database, settings) do
    case not_revoked(conn, instance, uid, database, settings) do
      {:ok, []} ->
        marked_and_deleted(conn, instance, database, uid)

      {:ok, deployments} ->
        {:waits,
         "the grants Job of #{Enum.join(deployments, ", ")}, which takes back what " <>
           "ehos_sessions holds on its schema"}

      {:error, message} ->
        {:error, message}
    end
  end

  # The deployments bound to a schema of the instance whose grants Job of this image has not
  # succeeded yet. One being removed is not waited for: its schema is dropped or kept.
  defp not_revoked(conn, instance, uid, database, settings) do
    schemas = for %{"name" => name} <- get_in(database, ["spec", "schemas"]) || [], do: name

    Enum.reduce_while(schemas, {:ok, []}, fn schema, {:ok, waiting} ->
      case deployments(conn, schema) do
        {:ok, deployments} ->
          {:cont, {:ok, waiting ++ pending(deployments, instance, uid, settings)}}

        {:error, message} ->
          {:halt, {:error, message}}
      end
    end)
  end

  defp deployments(conn, schema) do
    case Kube.current().list(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosDeployment",
           Ehos.Cluster.namespace(),
           %{Ehos.Cluster.schema_label() => schema}
         ) do
      {:ok, deployments} -> {:ok, deployments}
      {:error, reason} -> {:error, "listing EhosDeployment: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp pending(deployments, instance, uid, settings) do
    for %{"metadata" => metadata} = deployment <- deployments,
        not Map.has_key?(metadata, "deletionTimestamp"),
        {:ok, %Binding{resource: ^instance} = binding} <- [Binding.from_deployment(deployment)],
        get_in(deployment, ["status", "grantsJob"]) != Binding.job_name(binding, settings, uid),
        do: metadata["name"]
  end

  defp written(conn, instance) do
    case Kube.current().apply(conn, Binding.sessions_role_disarmed(instance)) do
      :ok ->
        {:waits, "CloudNativePG to disarm ehos_sessions"}

      {:error, reason} ->
        {:error, "writing ehos_sessions disarmed: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp deleted(conn, instance) do
    name = Binding.sessions_object_name(instance)

    case Kube.current().delete(conn, @cnpg, "DatabaseRole", @data, name) do
      result when result in [:ok, {:error, :not_found}] ->
        {:waits, "CloudNativePG to drop ehos_sessions"}

      {:error, reason} ->
        {:error, "deleting #{name}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  # Marked first, so a pass that finds the mark and no object knows the role was dropped, and
  # never writes the object again.
  defp marked_and_deleted(conn, instance, database, uid) do
    changes = %{"metadata" => %{"annotations" => %{Binding.sessions_dropped_mark() => uid}}}

    case Kube.current().merge(conn, database, changes) do
      :ok -> deleted(conn, instance)
      {:error, reason} -> {:error, "marking #{name(database)}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp apps_database(conn, instance) do
    name = Binding.database_name(instance)

    case Kube.current().get(conn, @cnpg, "Database", @data, name) do
      {:ok, database} -> {:ok, database}
      {:error, :not_found} -> made(conn, instance)
      {:error, reason} -> {:error, "reading #{name}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  # An instance no binding reached has no Database object: one with no schema holds its mark.
  # The next pass reads it, with what the API server gave it.
  defp made(conn, instance) do
    database = Binding.database(instance, [])

    case Kube.current().create(conn, database) do
      result when result in [:ok, {:error, :already_exists}] ->
        {:waits, "the operator's next pass, which reads #{name(database)}"}

      {:error, reason} ->
        {:error, "making #{name(database)}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp role_object(conn, instance) do
    name = Binding.sessions_object_name(instance)

    case Kube.current().get(conn, @cnpg, "DatabaseRole", @data, name) do
      {:ok, role} -> {:ok, role}
      {:error, :not_found} -> {:ok, nil}
      {:error, reason} -> {:error, "reading #{name}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  # Every field the disarmed object sets, as it sets it: the instance's own name aside.
  defp disarmed?(nil), do: false

  defp disarmed?(%{"spec" => spec}) do
    wanted = Map.delete(Binding.sessions_role_disarmed("")["spec"], "cluster")

    Map.take(spec, Map.keys(wanted)) == wanted and not Map.has_key?(spec, "passwordSecret") and
      not Map.has_key?(spec, "validUntil")
  end

  defp applied?(%{"metadata" => metadata, "status" => %{"applied" => true} = status}),
    do: status["observedGeneration"] == metadata["generation"]

  defp applied?(_role), do: false

  # CloudNativePG's own words where it could not apply or drop the role: a schema kept from a
  # removed deployment refuses the drop, which the guide says how to end.
  defp refusal(%{"status" => %{"message" => message}}) when is_binary(message) and message != "",
    do: ", which says: #{message}"

  defp refusal(_role), do: ""

  defp annotation(object, key), do: get_in(object, ["metadata", "annotations", key])

  defp name(%{"metadata" => %{"name" => name}}), do: name

  # Read again, since this call may have marked it. Written and logged only when it changes; a
  # write that fails is left to the next call.
  defp reported(conn, instance, result) do
    waits = waits(result)
    name = Binding.database_name(instance)

    with {:ok, database} <- Kube.current().get(conn, @cnpg, "Database", @data, name),
         false <- annotation(database, Binding.sessions_waits_mark()) == waits do
      log(instance, result)
      changes = %{"metadata" => %{"annotations" => %{Binding.sessions_waits_mark() => waits}}}
      Kube.current().merge(conn, database, changes)
    end

    result
  end

  defp waits({:waits, what}), do: what
  defp waits({:error, message}), do: message
  defp waits(:dropped), do: nil

  defp log(instance, :dropped),
    do: Logger.info("The instance #{instance} has no ehos_sessions (D-171).")

  defp log(instance, {:waits, what}),
    do: Logger.info("The instance #{instance}'s ehos_sessions waits for #{what} (D-171).")

  defp log(instance, {:error, message}),
    do: Logger.warning("The instance #{instance}'s ehos_sessions: #{message} (D-171).")
end
