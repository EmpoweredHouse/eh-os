defmodule Ehos.Installation.Cluster do
  @moduledoc """
  What the governance plane lists from the cluster to show what the installation uses (D-90): the
  nodes, their metrics, the environments' quotas and their pods' metrics. Each is one `list`, the
  only verb its `ClusterRole` `ehos-governance-usage` allows.

  A behaviour, so the console and its tests do not need a cluster (`Ehos.Installation.ClusterMock`
  in tests). The implementation is `Ehos.Installation.Cluster.Kubernetes`, chosen with
  `config :ehos, :installation_cluster`. Every call answers within
  `Ehos.Environments.Cluster.timeout/0`.
  """

  @typedoc """
  What is listed:

    * `:nodes` — the cluster's `Node` objects;
    * `:node_metrics` — `metrics.k8s.io`'s `NodeMetrics`;
    * `:quotas` — the `ResourceQuota` objects the operator made, one per environment;
    * `:pod_metrics` — `metrics.k8s.io`'s `PodMetrics` for the pods the operator made.
  """
  @type kind :: :nodes | :node_metrics | :quotas | :pod_metrics

  @doc """
  The items of one list, as the API server returned them: each is checked by its reader, which
  reads past one that is not an object (`Ehos.Installation.read/1`).
  """
  @callback list(kind()) :: {:ok, [term()]} | {:error, Ehos.Cluster.error()}

  @doc "The implementation configured for this node."
  @spec impl() :: module()
  def impl,
    do: Application.get_env(:ehos, :installation_cluster, Ehos.Installation.Cluster.Kubernetes)
end
