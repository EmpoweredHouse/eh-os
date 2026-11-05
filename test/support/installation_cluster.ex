defmodule Ehos.InstallationCluster do
  @moduledoc """
  What the cluster lists for an installation's reading (D-90), shaped as the API server and
  metrics-server answer, from the local k3d cluster: one node, and for each environment its quota
  and its pods' metrics. `mock_list/1` and `mock_list_failing/1` serve them through
  `Ehos.Installation.ClusterMock`.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Hammox

  @doc "A node of 14 CPUs and 8024876Ki of memory, the local cluster's."
  @spec node_object(String.t()) :: map()
  def node_object(name \\ "k3d-ehos-server-0") do
    %{
      "metadata" => %{"name" => name},
      "status" => %{
        "capacity" => %{"cpu" => "14", "memory" => "8024876Ki", "pods" => "110"},
        "allocatable" => %{"cpu" => "14", "memory" => "8024876Ki", "pods" => "110"}
      }
    }
  end

  @doc "The node's metrics: 299373016n of CPU and 4752292Ki of memory."
  @spec node_metrics(String.t()) :: map()
  def node_metrics(name \\ "k3d-ehos-server-0") do
    %{
      "metadata" => %{"name" => name},
      "usage" => %{"cpu" => "299373016n", "memory" => "4752292Ki"}
    }
  end

  @doc "The operator's quota in `environment`'s namespace, with what is requested against it."
  @spec quota(String.t(), map()) :: map()
  def quota(environment, used \\ %{}) do
    hard = %{
      "limits.memory" => "8Gi",
      "pods" => "20",
      "requests.cpu" => "2",
      "requests.memory" => "4Gi"
    }

    %{
      "metadata" => %{
        "name" => "ehos-environment",
        "namespace" => "ehos-env-" <> environment,
        "labels" => %{
          "app.kubernetes.io/managed-by" => "ehos-operator",
          "ehos.empowered.house/environment" => environment
        }
      },
      "spec" => %{"hard" => hard},
      "status" => %{
        "hard" => hard,
        "used" =>
          Map.merge(
            %{
              "limits.memory" => "0",
              "pods" => "0",
              "requests.cpu" => "0",
              "requests.memory" => "0"
            },
            used
          )
      }
    }
  end

  @doc "A workload pod's metrics, of `application` in `environment`."
  @spec pod_metrics(String.t(), String.t(), String.t(), String.t()) :: map()
  def pod_metrics(environment, application, cpu, memory) do
    %{
      "metadata" => %{
        "name" => "#{application}-#{System.unique_integer([:positive])}",
        "namespace" => "ehos-env-" <> environment,
        "labels" => %{
          "app.kubernetes.io/component" => "workload",
          "app.kubernetes.io/managed-by" => "ehos-operator",
          "ehos.empowered.house/application" => application,
          "ehos.empowered.house/environment" => environment
        }
      },
      "containers" => [%{"name" => "app", "usage" => %{"cpu" => cpu, "memory" => memory}}]
    }
  end

  @doc """
  Serves each kind's list from `lists`, a map of kind to items or to `{:error, reason}`; a kind
  left out is an empty list.
  """
  @spec mock_list(map()) :: :ok
  def mock_list(lists) do
    stub(Ehos.Installation.ClusterMock, :list, fn kind ->
      case Map.get(lists, kind, []) do
        {:error, reason} -> {:error, reason}
        items -> {:ok, items}
      end
    end)

    :ok
  end

  @doc "Answers every list with `{:error, reason}`, as a cluster that does not answer would."
  @spec mock_list_failing(Ehos.Cluster.error()) :: :ok
  def mock_list_failing(reason) do
    stub(Ehos.Installation.ClusterMock, :list, fn _kind -> {:error, reason} end)
    :ok
  end
end
