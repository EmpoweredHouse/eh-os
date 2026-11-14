defmodule Ehos.Operator.KeeperRole do
  @moduledoc """
  Writes `ehos_keeper`, the keeper's role, on each data instance through CloudNativePG (D-171), and
  lends it, one at a time, an ended session's role that CloudNativePG cannot drop because it owns
  something. `Ehos.Operator.InstanceController` runs it for every `Cluster` in `ehos-data` when one
  is added and every 30 seconds.

  The role signs in with a certificate CloudNativePG issues, `<object>-client-cert`, and no
  password, within 3 connections, as a member of `pg_signal_backend` and
  `pg_use_reserved_connections`. It is kept when its object goes, and its object is never deleted.

  A session's role owns something when it made a large object or set default privileges as
  itself. Its `DatabaseRole` then stays being deleted, and CloudNativePG says why. Each call:

    1. finds the sessions' roles on the instance that CloudNativePG cannot drop for that reason,
       keeping the one it lent already while it is there, or else lending the first;
    2. writes the keeper's object with that role beside its two predefined roles, or with none;
    3. once CloudNativePG has applied the membership, touches the lent role's object, so
       CloudNativePG tries the drop again after the keeper's `DROP OWNED BY` rather than at its
       interval. The role is taken out at the call after it is gone.
  """

  alias Ehos.Operator.{Binding, Environment, Kube, Session}

  @data Binding.data_namespace()
  @cnpg "postgresql.cnpg.io/v1"
  @role "ehos_keeper"
  @predefined ["pg_signal_backend", "pg_use_reserved_connections"]
  @retried "ehos.empowered.house/drop-retried"
  @session ~r/\Aehos_s_[a-z0-9]{20}\z/

  @typedoc """
  Where the keeper's role stands on an instance: written and applied, with the role it lends if
  any; waiting for CloudNativePG; or an error.
  """
  @type result ::
          {:kept, String.t() | nil} | :deleting | {:waits, String.t()} | {:error, String.t()}

  @doc "The keeper's role's name on every instance."
  @spec role() :: String.t()
  def role, do: @role

  @doc "The name of `instance`'s keeper's `DatabaseRole`."
  @spec object_name(String.t()) :: String.t()
  def object_name(instance), do: instance <> "-ehos-keeper"

  @doc """
  The Secret CloudNativePG issues the keeper's client certificate in, for `instance`; the chart
  mounts it into the keeper's pod.
  """
  @spec certificate_secret(String.t()) :: String.t()
  def certificate_secret(instance), do: object_name(instance) <> "-client-cert"

  @doc """
  The keeper's `DatabaseRole` on `instance`, with `lent`, an ended session's role, among its
  memberships, or none.
  """
  @spec database_role(String.t(), String.t() | nil) :: map()
  def database_role(instance, lent \\ nil) do
    {managed_by, operator} = Environment.managed_by()

    %{
      "apiVersion" => @cnpg,
      "kind" => "DatabaseRole",
      "metadata" => %{
        "name" => object_name(instance),
        "namespace" => @data,
        "labels" => %{managed_by => operator, "ehos.empowered.house/resource" => instance}
      },
      "spec" => %{
        "cluster" => %{"name" => instance},
        "name" => @role,
        "comment" => "EHOS: ends sessions' connections past their end, and reads no schema",
        "login" => true,
        "connectionLimit" => 3,
        "disablePassword" => true,
        "clientCertificate" => %{"enabled" => true},
        "inRoles" => @predefined ++ List.wrap(lent),
        "databaseRoleReclaimPolicy" => "retain"
      }
    }
  end

  @doc """
  Takes the next step for `cluster`, a CloudNativePG `Cluster` in `ehos-data` as the API server
  returned it.
  """
  @spec keep(K8s.Conn.t(), map()) :: result()
  # A Cluster being deleted gets nothing more, as Ehos.Operator.SessionsRole does.
  def keep(_conn, %{"metadata" => %{"deletionTimestamp" => _at}}), do: :deleting

  def keep(conn, %{"metadata" => %{"name" => instance}}) do
    with {:ok, keeper} <- keeper_object(conn, instance),
         {:ok, owning} <- owning(conn, instance) do
      lent = lent(keeper, owning)
      step(conn, keeper, database_role(instance, lent), {lent, owning})
    end
  end

  defp step(conn, nil, wanted, _lending), do: created(conn, wanted)

  defp step(conn, keeper, wanted, {lent, owning}) do
    cond do
      changed?(keeper, wanted) ->
        written_again(conn, keeper, wanted)

      not Session.applied?(keeper) ->
        {:waits, "CloudNativePG to apply #{@role}#{refusal(keeper)}"}

      lent == nil ->
        {:kept, nil}

      true ->
        retried(conn, Enum.find(owning, &(role_name(&1) == lent)), lent)
    end
  end

  # Each field the operator writes, as it writes it: CloudNativePG may default others.
  defp changed?(keeper, wanted),
    do: Map.take(keeper["spec"], Map.keys(wanted["spec"])) != wanted["spec"]

  # The role lent already, while CloudNativePG still cannot drop it; else the first by name.
  defp lent(keeper, owning) do
    names = owning |> Enum.map(&role_name/1) |> Enum.sort()
    current = keeper && Enum.find(keeper["spec"]["inRoles"] || [], &(&1 =~ @session))

    if current in names, do: current, else: List.first(names)
  end

  # The sessions' roles on the instance whose objects are being deleted and that CloudNativePG
  # could not drop because something depends on them (PostgreSQL's 2BP01).
  defp owning(conn, instance) do
    {managed_by, operator} = Environment.managed_by()

    case Kube.current().list(conn, @cnpg, "DatabaseRole", @data, %{managed_by => operator}) do
      {:ok, roles} ->
        {:ok,
         Enum.filter(roles, fn role ->
           get_in(role, ["metadata", "labels", Session.session_label()]) != nil and
             get_in(role, ["spec", "cluster", "name"]) == instance and
             Map.has_key?(role["metadata"], "deletionTimestamp") and
             role_name(role) =~ @session and owns?(role)
         end)}

      {:error, reason} ->
        {:error, "listing sessions' DatabaseRoles: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp owns?(%{"status" => %{"message" => message}}) when is_binary(message),
    do:
      String.contains?(message, "2BP01") or
        String.contains?(message, "cannot be dropped because some objects depend on it")

  defp owns?(_role), do: false

  defp created(conn, wanted) do
    case Kube.current().create(conn, wanted) do
      result when result in [:ok, {:error, :already_exists}] ->
        {:waits, "CloudNativePG to apply #{@role}"}

      {:error, reason} ->
        {:error, "writing #{@role}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  # D-171: a merge patch replaces the whole list, so the role it lent is taken out, and another
  # lent, in one change; any field someone changed is put back with it.
  defp written_again(conn, keeper, wanted) do
    case Kube.current().merge(conn, keeper, %{"spec" => wanted["spec"]}) do
      :ok -> {:waits, "CloudNativePG to apply #{@role} as the operator wrote it again"}
      {:error, reason} -> {:error, "writing #{@role}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp retried(conn, role, lent) do
    changes = %{
      "metadata" => %{
        "annotations" => %{@retried => DateTime.utc_now() |> DateTime.to_unix() |> to_string()}
      }
    }

    case Kube.current().merge(conn, role, changes) do
      :ok -> {:kept, lent}
      {:error, :not_found} -> {:kept, lent}
      {:error, reason} -> {:error, "touching #{lent}'s object: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp keeper_object(conn, instance) do
    name = object_name(instance)

    case Kube.current().get(conn, @cnpg, "DatabaseRole", @data, name) do
      {:ok, role} -> {:ok, role}
      {:error, :not_found} -> {:ok, nil}
      {:error, reason} -> {:error, "reading #{name}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp refusal(%{"status" => %{"message" => message}}) when is_binary(message) and message != "",
    do: ", which says: #{message}"

  defp refusal(_role), do: ""

  defp role_name(role), do: get_in(role, ["spec", "name"]) || ""
end
