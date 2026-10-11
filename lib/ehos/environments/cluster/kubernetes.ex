defmodule Ehos.Environments.Cluster.Kubernetes do
  @moduledoc """
  `Ehos.Environments.Cluster` through the Kubernetes API, as the governance plane's own service
  account in the cluster, or a kubeconfig context in development: `config :ehos,
  Ehos.Environments.Cluster, conn: …`, as `Ehos.Cluster.connect/1` takes it.
  """

  @behaviour Ehos.Environments.Cluster

  alias Ehos.Environments.Cluster
  alias Ehos.Environments.Environment

  @api_version "#{Ehos.Cluster.group()}/v1alpha1"
  @kind "EhosEnvironment"
  @field_manager "ehos-governance"

  @impl true
  def apply_environment(%Environment{name: name, type: type}) do
    object = %{
      "apiVersion" => @api_version,
      "kind" => @kind,
      "metadata" => %{"name" => name, "namespace" => Ehos.Cluster.namespace()},
      "spec" => %{"type" => Atom.to_string(type)}
    }

    object
    |> K8s.Client.apply(field_manager: @field_manager, force: true)
    |> run()
  end

  @impl true
  def delete_environment(name) do
    case @api_version |> K8s.Client.delete(@kind, path(name)) |> run() do
      {:error, :not_found} -> :ok
      result -> result
    end
  end

  @impl true
  def environment_status(name) do
    with {:ok, object} <- @api_version |> K8s.Client.get(@kind, path(name)) |> run() do
      {:ok, Cluster.status(object)}
    end
  end

  @impl true
  def environment_statuses do
    operation = K8s.Client.list(@api_version, @kind, namespace: Ehos.Cluster.namespace())

    with {:ok, %{"items" => items}} <- run(operation) do
      {:ok, Map.new(items, &{&1["metadata"]["name"], Cluster.status(&1)})}
    end
  end

  defp path(name), do: [namespace: Ehos.Cluster.namespace(), name: name]

  defp run(operation) do
    with {:ok, conn} <- conn() do
      Ehos.Cluster.run(conn, operation, Cluster.timeout())
    end
  end

  @doc """
  The governance plane's connection to the Kubernetes API, as `config :ehos,
  Ehos.Environments.Cluster, conn: …` names it, for every client of its own: environments,
  deployments and the installation's reading. Built for each call: from a service account it reads
  the token the kubelet renews.
  """
  @spec conn() :: {:ok, K8s.Conn.t()} | {:error, :not_configured | String.t()}
  def conn do
    case Keyword.fetch(Application.get_env(:ehos, Cluster, []), :conn) do
      {:ok, connection} -> Ehos.Cluster.connect(connection)
      :error -> {:error, :not_configured}
    end
  end
end
