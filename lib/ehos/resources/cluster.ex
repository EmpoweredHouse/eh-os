defmodule Ehos.Resources.Cluster do
  @moduledoc """
  What the governance plane reads of the databases outside the installation: each `EhosResource`
  object, which the chart writes and the operator checks (D-170). It reads them as it reads the
  cluster's nodes (D-90), with the `get` and `list` its `Role` allows, and writes nothing.

  A behaviour, so the console and its tests do not need a cluster (`Ehos.Resources.ClusterMock` in
  tests). The implementation is `Ehos.Resources.ClusterImpl`, chosen at compile time with
  `config :ehos, Ehos.Resources.Cluster, impl: …` (D-160). Every call answers within
  `Ehos.Environments.Cluster.timeout/0`: a deployment's decision reads one in its transaction.
  """

  @doc """
  The `EhosResource` object of the resource named `name`, as the API server returned it, or
  `{:error, :not_found}` when there is none.
  """
  @callback resource_object(name :: String.t()) :: {:ok, map()} | {:error, Ehos.Cluster.error()}

  @doc "Every `EhosResource` object in EHOS's namespace, unchecked."
  @callback resource_objects() :: {:ok, [term()]} | {:error, Ehos.Cluster.error()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Resources.ClusterImpl do
  @moduledoc """
  `Ehos.Resources.Cluster` through the Kubernetes API, with the connection the governance plane
  uses for EHOS objects (`Ehos.Environments.Cluster.conn/0`).
  """

  @behaviour Ehos.Resources.Cluster

  alias Ehos.Cluster.Client
  alias Ehos.Environments.Cluster, as: EnvironmentsCluster

  @api_version "#{Ehos.Cluster.group()}/v1alpha1"
  @kind "EhosResource"

  @impl true
  def resource_object(name) do
    @api_version
    |> K8s.Client.get(@kind, namespace: Ehos.Cluster.namespace(), name: name)
    |> read()
  end

  @impl true
  def resource_objects do
    @api_version
    |> K8s.Client.list(@kind, namespace: Ehos.Cluster.namespace())
    |> read()
    |> Ehos.Cluster.items()
  end

  defp read(operation) do
    with {:ok, conn} <- EnvironmentsCluster.conn() do
      Client.current().read(conn, operation, EnvironmentsCluster.timeout())
    end
  end
end
