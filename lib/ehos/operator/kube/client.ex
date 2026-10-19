defmodule Ehos.Operator.Kube.Client do
  @moduledoc """
  `Ehos.Operator.Kube` through the `k8s` library, as the operator's field manager, each call
  bounded by `Ehos.Operator.Kube.timeout/0` (`Ehos.Cluster.run/3`).
  """

  @behaviour Ehos.Operator.Kube

  alias Ehos.Operator.Kube

  @field_manager "ehos-operator"

  @impl true
  def create(conn, manifest), do: manifest |> K8s.Client.create() |> run(conn)

  @impl true
  def apply(conn, manifest),
    do: manifest |> K8s.Client.apply(field_manager: @field_manager, force: true) |> run(conn)

  @impl true
  def get(conn, api_version, kind, namespace, name) do
    api_version |> K8s.Client.get(kind, path(namespace, name)) |> run(conn)
  end

  @impl true
  # An empty selector would list every object of the kind in the namespace.
  def list(_conn, _api_version, _kind, _namespace, labels) when labels == %{},
    do: {:error, {:invalid, "a list names at least one label"}}

  def list(conn, api_version, kind, namespace, labels) do
    operation =
      api_version |> K8s.Client.list(kind, namespace: namespace) |> K8s.Selector.label(labels)

    with {:ok, list} <- run(operation, conn), do: {:ok, list["items"] || []}
  end

  # Background propagation: a Job's pods go with it, where the API's default for Jobs leaves them.
  @impl true
  def delete(conn, api_version, kind, namespace, name) do
    api_version
    |> K8s.Client.delete(kind, path(namespace, name))
    |> K8s.Operation.put_query_param(:propagationPolicy, "Background")
    |> run(conn)
  end

  @impl true
  def put_finalizers(conn, object, finalizers),
    do: merge(conn, object, %{"metadata" => %{"finalizers" => finalizers}})

  @impl true
  def merge(conn, object, changes) do
    patch =
      Map.merge(changes, %{
        "apiVersion" => object["apiVersion"],
        "kind" => object["kind"],
        "metadata" =>
          Map.merge(Map.get(changes, "metadata", %{}), %{
            "name" => object["metadata"]["name"],
            "namespace" => object["metadata"]["namespace"],
            "resourceVersion" => object["metadata"]["resourceVersion"]
          })
      })

    patch |> K8s.Client.patch(:merge) |> run(conn)
  end

  # As bonny's own status step applies it, under the same field manager, and bounded as every call
  # here is.
  @impl true
  def apply_status(conn, object) do
    object = object |> Bonny.Resource.drop_managed_fields() |> Bonny.Resource.drop_rv()

    object["apiVersion"]
    |> K8s.Client.apply(
      {object["kind"], "Status"},
      [namespace: object["metadata"]["namespace"], name: object["metadata"]["name"]],
      object,
      field_manager: @field_manager,
      force: true
    )
    |> run(conn)
  end

  defp path(nil, name), do: [name: name]
  defp path(namespace, name), do: [namespace: namespace, name: name]

  defp run(operation, conn), do: Ehos.Cluster.run(conn, operation, Kube.timeout())
end
