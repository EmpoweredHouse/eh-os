defmodule Ehos.Operator.EnvironmentTeardown do
  @moduledoc """
  Takes an environment's namespace down: its addresses in `ehos-addresses` first (D-117), then the
  namespace, which takes everything in it, once no deployment names the environment (D-100).

  `Ehos.Operator.EnvironmentController` does it for an object it holds with its finalizer, and for
  one deleted without it; `Ehos.Operator.NamespaceController` for a namespace whose object is gone,
  however that came about (D-170).
  """

  require Logger

  alias Ehos.Operator.{Environment, Kube, Workload}

  @doc """
  Deletes `namespace`, a namespace as the API server returned it, when it is an environment's that
  the operator made and its `EhosEnvironment` is gone: none of that name exists, or the one that
  does has another uid than the namespace's label (D-170). One whose object exists, or cannot be
  read, is left, as is one being deleted already, or one a deployment still names.
  """
  @spec left_behind(K8s.Conn.t(), map()) :: :ok
  def left_behind(conn, %{"metadata" => metadata} = namespace) do
    name = (metadata["labels"] || %{})[Environment.environment_label()]

    if is_binary(name) and metadata["name"] == Environment.namespace_name(name) and
         Environment.ours?(namespace, name) and not is_map_key(metadata, "deletionTimestamp") do
      left_behind(conn, namespace, name, object(conn, name))
    else
      :ok
    end
  end

  defp left_behind(conn, namespace, name, {:ok, object}) do
    if Environment.ours?(namespace, name, object["metadata"]["uid"]),
      do: :ok,
      else: gone(conn, namespace, name)
  end

  defp left_behind(conn, namespace, name, :none), do: gone(conn, namespace, name)
  defp left_behind(_conn, _namespace, _name, :unknown), do: :ok

  defp gone(conn, namespace, name) do
    if deployments_left?(conn, name) do
      :ok
    else
      Logger.info("The environment #{name} is gone, and its namespace with it.")
      # One not torn down is logged, and tried again at the next pass.
      _done = torn_down(conn, name, namespace)
      :ok
    end
  end

  defp object(conn, name) do
    case Kube.current().get(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosEnvironment",
           Ehos.Cluster.namespace(),
           name
         ) do
      {:ok, object} ->
        {:ok, object}

      {:error, :not_found} ->
        :none

      {:error, reason} ->
        Logger.warning("Environment #{name}: cannot read its object: #{describe(reason)}")
        :unknown
    end
  end

  @doc """
  Whether a deployment still names the environment `name`.

  D-100: a deployment there still being removed may run its reclaim Job in the namespace, so the
  namespace waits for every deployment that names the environment, which the governance plane
  labels with it. One that cannot be listed is waited for too.
  """
  @spec deployments_left?(K8s.Conn.t(), String.t()) :: boolean()
  def deployments_left?(conn, name) do
    case Kube.current().list(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosDeployment",
           Ehos.Cluster.namespace(),
           %{Environment.environment_label() => name}
         ) do
      {:ok, deployments} ->
        left = Enum.filter(deployments, &(get_in(&1, ["spec", "environment"]) == name))

        if left != [] do
          Logger.info(
            "Environment #{name}: waiting for #{length(left)} deployment(s) to be removed " <>
              "before its namespace."
          )
        end

        left != []

      {:error, reason} ->
        Logger.warning("Environment #{name}: cannot list its deployments: #{describe(reason)}")
        true
    end
  end

  @doc """
  Removes the environment `name`'s addresses, then deletes `namespace`. `:error` when an address
  could not be removed, which holds the namespace until the next pass.
  """
  @spec torn_down(K8s.Conn.t(), String.t(), map()) :: :ok | :error
  def torn_down(conn, name, namespace) do
    with :ok <- addresses_removed(conn, name, namespace),
         do: namespace_deleted(conn, namespace["metadata"]["name"])
  end

  @doc """
  Removes the addresses the environment `name`'s deployments left in `ehos-addresses` (D-117): those
  its namespace's uid labels, so none of an environment made again under its name, or, with no
  namespace left, those its name labels. Ingresses first, each taking its certificate with it, then
  Services. `:error` when one cannot be listed or removed.
  """
  @spec addresses_removed(K8s.Conn.t(), String.t(), map() | nil) :: :ok | :error
  def addresses_removed(conn, name, namespace) do
    labels = address_labels(name, namespace)

    Enum.reduce_while([{"networking.k8s.io/v1", "Ingress"}, {"v1", "Service"}], :ok, fn
      {api_version, kind}, :ok ->
        case removed_all(conn, api_version, kind, labels) do
          :ok ->
            {:cont, :ok}

          {:error, reason} ->
            Logger.warning(
              "Environment #{name}: cannot remove its #{kind} addresses: #{describe(reason)}"
            )

            {:halt, :error}
        end
    end)
  end

  defp address_labels(name, nil) do
    {managed_by, operator} = Environment.managed_by()
    %{managed_by => operator, Environment.environment_label() => name}
  end

  defp address_labels(name, namespace) do
    Map.put(
      address_labels(name, nil),
      Workload.namespace_uid_label(),
      namespace["metadata"]["uid"]
    )
  end

  defp removed_all(conn, api_version, kind, labels) do
    namespace = Workload.addresses_namespace()

    case Kube.current().list(conn, api_version, kind, namespace, labels) do
      {:ok, objects} -> each_removed(conn, api_version, kind, namespace, objects)
      {:error, :not_found} -> :ok
      error -> error
    end
  end

  defp each_removed(conn, api_version, kind, namespace, objects) do
    Enum.reduce_while(objects, :ok, fn %{"metadata" => %{"name" => object}}, :ok ->
      case removed(conn, api_version, kind, namespace, object) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp removed(conn, api_version, kind, namespace, name) do
    case Kube.current().delete(conn, api_version, kind, namespace, name) do
      result when result in [:ok, {:error, :not_found}] -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp namespace_deleted(conn, namespace) do
    case Kube.current().delete(conn, "v1", "Namespace", nil, namespace) do
      result when result in [:ok, {:error, :not_found}] ->
        Logger.info("Deleting the namespace #{namespace}.")
        :ok

      {:error, reason} ->
        Logger.warning("Cannot delete #{namespace}: #{describe(reason)}")
        :error
    end
  end

  defp describe(reason), do: Ehos.Cluster.describe(reason)
end
