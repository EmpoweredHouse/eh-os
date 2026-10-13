defmodule Ehos.Deployments.Cluster.Kubernetes do
  @moduledoc """
  `Ehos.Deployments.Cluster` through the Kubernetes API, as the governance plane's own service
  account in the cluster, or a kubeconfig context in development: the connection
  `Ehos.Environments.Cluster` is configured with, since both write EHOS objects as the same
  account.
  """

  @behaviour Ehos.Deployments.Cluster

  alias Ehos.Deployments.Cluster
  alias Ehos.Environments.Cluster.Kubernetes, as: Connection

  @api_version "#{Ehos.Cluster.group()}/v1alpha1"
  @field_manager "ehos-governance"

  @impl true
  def apply_application(name) do
    %{
      "apiVersion" => @api_version,
      "kind" => "EhosApplication",
      "metadata" => %{"name" => name, "namespace" => Ehos.Cluster.namespace()},
      "spec" => %{"displayName" => name}
    }
    |> K8s.Client.apply(field_manager: @field_manager, force: true)
    |> run()
  end

  @impl true
  def apply_deployment(%{"application" => application, "environment" => environment} = spec) do
    %{
      "apiVersion" => @api_version,
      "kind" => "EhosDeployment",
      "metadata" => %{
        "name" => Cluster.name(application, environment),
        "namespace" => Ehos.Cluster.namespace(),
        # D-100: what an environment's namespace waits for, found by the environment's label, and
        # what names a schema, which the operator drops only when no other deployment does.
        "labels" => labels(spec)
      },
      "spec" => spec
    }
    |> K8s.Client.apply(field_manager: @field_manager, force: true)
    |> run()
  end

  defp labels(%{"application" => application, "environment" => environment} = spec) do
    labels = %{
      "ehos.empowered.house/application" => application,
      "ehos.empowered.house/environment" => environment
    }

    case spec do
      %{"data" => %{"schema" => schema}} -> Map.put(labels, "ehos.empowered.house/schema", schema)
      _no_database -> labels
    end
  end

  @impl true
  def deployment_spec(name) do
    operation =
      K8s.Client.get(@api_version, "EhosDeployment",
        namespace: Ehos.Cluster.namespace(),
        name: name
      )

    with {:ok, object} <- run(operation), do: {:ok, object["spec"] || %{}}
  end

  @impl true
  def deployment_objects do
    operation =
      K8s.Client.list(@api_version, "EhosDeployment", namespace: Ehos.Cluster.namespace())

    # An empty list may come back as `"items": null`.
    with {:ok, %{} = list} <- run(operation) do
      {:ok, Map.new(List.wrap(list["items"]), &{get_in(&1, ["metadata", "name"]), &1})}
    end
  end

  @impl true
  def delete_deployment(name) do
    operation =
      K8s.Client.delete(@api_version, "EhosDeployment",
        namespace: Ehos.Cluster.namespace(),
        name: name
      )

    case run(operation) do
      {:ok, _object} -> :ok
      {:error, :not_found} -> :ok
      error -> error
    end
  end

  defp run(operation) do
    with {:ok, conn} <- Connection.conn() do
      Ehos.Cluster.run(conn, operation, Cluster.timeout())
    end
  end
end
