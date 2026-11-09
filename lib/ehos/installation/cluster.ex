defmodule Ehos.Installation.Cluster do
  @moduledoc """
  What the governance plane lists from the cluster to show what the installation uses (D-90): the
  nodes, their metrics, the environments' quotas and their pods' metrics. Each is one `list`, the
  only verb its `ClusterRole` `ehos-governance-usage` allows; the addresses' certificates are
  listed for the installation's domain (`Ehos.Installation.Domain`).

  A behaviour, so the console and its tests do not need a cluster (`Ehos.Installation.ClusterMock`
  in tests). The implementation is `Ehos.Installation.ClusterImpl`, chosen at compile time with
  `config :ehos, Ehos.Installation.Cluster, impl: …` (D-160). Every call answers within
  `Ehos.Environments.Cluster.timeout/0`.
  """

  @typedoc """
  What is listed:

    * `:nodes` — the cluster's `Node` objects;
    * `:node_metrics` — `metrics.k8s.io`'s `NodeMetrics`;
    * `:quotas` — the `ResourceQuota` objects the operator made, one per environment;
    * `:pod_metrics` — `metrics.k8s.io`'s `PodMetrics` for the pods the operator made;
    * `:address_certificates` — cert-manager's `Certificate`s in the addresses' namespace
      (`Ehos.Cluster.addresses_namespace/0`), one for each application address (D-117), whose
      Role `ehos-governance-addresses` allows `list` alone (D-162).
  """
  @type kind :: :nodes | :node_metrics | :quotas | :pod_metrics | :address_certificates

  @doc """
  The items of one list, as the API server returned them, unchecked: `Ehos.Installation.read/1`
  reads past an item that is not an object.
  """
  @callback list(kind()) :: {:ok, [term()]} | {:error, Ehos.Cluster.error()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Installation.ClusterImpl do
  @moduledoc """
  `Ehos.Installation.Cluster` through the Kubernetes API, with the connection the governance plane
  uses for EHOS objects (`config :ehos, Ehos.Environments.Cluster, conn: …`).

  Its `ClusterRole` allows `list` on every node, quota and pod's metrics (D-90); RBAC cannot narrow
  a list to a label, so the quotas and the pods' metrics are narrowed here, to what the operator
  made (`app.kubernetes.io/managed-by=ehos-operator`).
  """

  @behaviour Ehos.Installation.Cluster

  alias Ehos.Cluster.Client
  alias Ehos.Environments.Cluster, as: EnvironmentsCluster

  @managed_by %{"app.kubernetes.io/managed-by" => "ehos-operator"}
  @metrics "metrics.k8s.io/v1beta1"

  @impl true
  def list(:nodes), do: "v1" |> K8s.Client.list("Node") |> items()
  def list(:node_metrics), do: @metrics |> K8s.Client.list("NodeMetrics") |> items()

  def list(:quotas) do
    "v1"
    |> K8s.Client.list("ResourceQuota", namespace: :all)
    |> K8s.Selector.label(@managed_by)
    |> items()
  end

  def list(:pod_metrics) do
    @metrics
    |> K8s.Client.list("PodMetrics", namespace: :all)
    |> K8s.Selector.label(@managed_by)
    |> items()
  end

  def list(:address_certificates) do
    "cert-manager.io/v1"
    |> K8s.Client.list("Certificate", namespace: Ehos.Cluster.addresses_namespace())
    |> items()
  end

  defp items(operation) do
    with {:ok, conn} <- EnvironmentsCluster.conn(),
         {:ok, %{"items" => items}} when is_list(items) <- read(conn, operation) do
      {:ok, items}
    else
      {:ok, _other} -> {:error, :not_a_list}
      {:error, reason} -> {:error, reason}
    end
  end

  defp read(conn, operation),
    do: Ehos.Cluster.read(Client.current().run(conn, operation, EnvironmentsCluster.timeout()))
end
