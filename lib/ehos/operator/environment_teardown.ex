defmodule Ehos.Operator.EnvironmentTeardown do
  @moduledoc """
  Takes an environment's namespace down: its addresses in `ehos-addresses` first, then the
  namespace, which takes everything in it, once no deployment that may run there names the
  environment (D-100).

  `Ehos.Operator.EnvironmentController` does it for an object it holds with its finalizer, and for
  one deleted without it; `Ehos.Operator.NamespaceController` for a namespace whose object is gone,
  however that came about (D-172), and then only for an ephemeral environment's (D-174).
  """

  require Logger

  alias Ehos.Operator.{Environment, Kube, Settings, Workload}
  alias Ehos.Operator.Nats.Accounts

  @doc """
  Deletes `namespace`, a namespace as the API server returned it, when it is an environment's that
  the operator made and its `EhosEnvironment` is gone: none of that name exists, or the one that
  does has another uid than the namespace's label (D-172). One whose object exists, or cannot be
  read, is left, as is one being deleted already, or one a deployment still names. When a later
  object of that name exists, only the deployments made before it count: the later object's never
  go into this namespace.

  Only a namespace labelled as an ephemeral environment's is deleted so (D-174). A production
  environment's, or one made before the type label, is left for a person, and logged: a cluster
  restore can bring namespaces back before their objects, or the objects with new uids.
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

  # A later object of the environment's name has deployments of its own, which never go into this
  # namespace (`Ehos.Operator.DeploymentController.Target`): only those made before it are waited for.
  defp left_behind(conn, namespace, name, {:ok, %{"metadata" => metadata}}) do
    if Environment.ours?(namespace, name, metadata["uid"]),
      do: :ok,
      else: gone(conn, namespace, name, metadata["creationTimestamp"])
  end

  defp left_behind(conn, namespace, name, :none), do: gone(conn, namespace, name, nil)
  defp left_behind(_conn, _namespace, _name, :unknown), do: :ok

  defp gone(conn, namespace, name, before) do
    cond do
      not ephemeral?(namespace) ->
        Logger.warning(
          "The namespace #{namespace["metadata"]["name"]} has no object of its own environment " <>
            "(none of its name, or one with another uid), and is left: its type is " <>
            "#{type(namespace)}, and the operator deletes only an ephemeral environment's on its own."
        )

      deployments_left?(conn, name, before) ->
        :ok

      # D-206: its account first, while the namespace's label still names its object's uid.
      account_removed(conn, name, uid(namespace)) != :ok ->
        :ok

      true ->
        Logger.info("The environment #{name} is gone, and its namespace with it.")
        # One not torn down is logged, and tried again at the next pass.
        _done = torn_down(conn, name, namespace)
    end

    :ok
  end

  defp ephemeral?(namespace), do: type(namespace) == "ephemeral"

  defp uid(namespace),
    do: get_in(namespace, ["metadata", "labels", Environment.environment_uid_label()])

  defp type(namespace),
    do:
      get_in(namespace, ["metadata", "labels", Environment.environment_type_label()]) ||
        "not known"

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
  def deployments_left?(conn, name), do: deployments_left?(conn, name, nil)

  defp deployments_left?(conn, name, before) do
    case Kube.current().list(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosDeployment",
           Ehos.Cluster.namespace(),
           %{Environment.environment_label() => name}
         ) do
      {:ok, deployments} ->
        left =
          Enum.filter(
            deployments,
            &(get_in(&1, ["spec", "environment"]) == name and made_before?(&1, before))
          )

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

  defp made_before?(_deployment, nil), do: true

  # Kubernetes writes every timestamp as RFC 3339 in UTC to the second, so two compare as text; one
  # without its own is waited for. Strictly before: a deployment of the later object made in its
  # second would hold this namespace for good, since it never leaves it. One of the earlier object's
  # made in that same second is not waited for, and goes into the later object's namespace instead.
  defp made_before?(%{"metadata" => %{"creationTimestamp" => made}}, before)
       when is_binary(made) and is_binary(before),
       do: made < before

  defp made_before?(_deployment, _before), do: true

  @doc """
  Removes the environment `name`'s addresses, then deletes `namespace`. `:error` when an address
  could not be removed, which holds the namespace until the next pass.
  """
  @spec torn_down(K8s.Conn.t(), String.t(), map()) :: :ok | :error
  def torn_down(conn, name, namespace) do
    with :ok <- addresses_removed(conn, name, namespace),
         do: namespace_deleted(conn, namespace["metadata"])
  end

  @doc """
  Removes the NATS account of the environment `name` whose object had the uid `uid`, with its
  streams (D-206): `:ok` when it is gone, was never made, or the installation runs no events;
  `:error`, logged, to try again at the next pass.
  """
  @spec account_removed(K8s.Conn.t(), String.t(), String.t() | nil) :: :ok | :error
  def account_removed(conn, name, uid),
    do: account_removed(conn, name, uid, Settings.current().nats())

  defp account_removed(_conn, _name, _uid, nil), do: :ok

  # A namespace from before its uid label: no account was made from a uid it does not carry.
  defp account_removed(_conn, _name, nil, _nats), do: :ok

  defp account_removed(conn, name, uid, nats) do
    conn
    |> Accounts.remove(Ehos.Cluster.namespace(), uid, nats, DateTime.utc_now())
    |> account_result(name)
  end

  defp account_result(:ok, _name), do: :ok

  defp account_result({:error, message}, name) do
    Logger.warning("Environment #{name}: cannot remove its account for events: #{message}")
    :error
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

  # By its uid too: a pass may act on a namespace read a while ago, and the namespace of that name
  # may be a later environment's by now.
  defp namespace_deleted(conn, %{"name" => namespace, "uid" => uid}) do
    case Kube.current().delete_exact(conn, "v1", "Namespace", nil, namespace, uid) do
      result when result in [:ok, {:error, :not_found}] ->
        Logger.info("Deleting the namespace #{namespace}.")
        :ok

      {:error, :conflict} ->
        Logger.info("The namespace #{namespace} is another one now, and is left.")
        :ok

      {:error, reason} ->
        Logger.warning("Cannot delete #{namespace}: #{describe(reason)}")
        :error
    end
  end

  defp describe(reason), do: Ehos.Cluster.describe(reason)
end
