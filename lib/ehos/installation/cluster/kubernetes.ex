defmodule Ehos.Installation.Cluster.Kubernetes do
  @moduledoc """
  `Ehos.Installation.Cluster` through the Kubernetes API, with the connection the governance plane
  uses for EHOS objects (`config :ehos, Ehos.Environments.Cluster, conn: …`).

  Its `ClusterRole` allows `list` on every node, quota and pod's metrics (D-90); RBAC cannot narrow
  a list to a label, so the quotas and the pods' metrics are narrowed here, to what the operator
  made (`app.kubernetes.io/managed-by=ehos-operator`).
  """

  @behaviour Ehos.Installation.Cluster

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

  defp items(operation) do
    with {:ok, conn} <- conn(),
         {:ok, %{"items" => items}} when is_list(items) <-
           Ehos.Cluster.run(conn, operation, Ehos.Environments.Cluster.timeout()) do
      {:ok, items}
    else
      {:ok, _other} -> {:error, :not_a_list}
      {:error, reason} -> {:error, reason}
    end
  end

  # Built for each call, as `Ehos.Environments.Cluster.Kubernetes` builds it.
  defp conn do
    case Keyword.fetch(Application.get_env(:ehos, Ehos.Environments.Cluster, []), :conn) do
      {:ok, connection} -> Ehos.Cluster.connect(connection)
      :error -> {:error, :not_configured}
    end
  end
end
