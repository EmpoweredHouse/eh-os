defmodule Ehos.Installation.Cluster.KubernetesTest do
  # D-90: the governance plane lists the nodes, the quotas and the metrics API, each with one
  # `list`, and narrows the quotas and pods to what the operator made, over HTTPS against a fake
  # API server.
  #
  # Not async: the connection is read from the application's environment, which the tests set.
  use ExUnit.Case, async: false

  import Ehos.FakeKubernetes, only: [respond: 3, status: 4]

  alias Ehos.FakeKubernetes
  alias Ehos.Installation.Cluster.Kubernetes

  @moduletag :tmp_dir
  @moduletag evidence: "D-90"

  defp serve(%{tmp_dir: dir}, handler, opts \\ []) do
    %{kubeconfig: path} = FakeKubernetes.start!(dir, handler, opts)
    previous = Application.get_env(:ehos, Ehos.Environments.Cluster)
    Application.put_env(:ehos, Ehos.Environments.Cluster, conn: {:kubeconfig, path, "fake"})

    on_exit(fn ->
      if previous,
        do: Application.put_env(:ehos, Ehos.Environments.Cluster, previous),
        else: Application.delete_env(:ehos, Ehos.Environments.Cluster)
    end)
  end

  test "lists each kind once, cluster-wide, the quotas and pods by the operator's label",
       context do
    test = self()

    serve(context, fn conn ->
      send(test, {conn.method, conn.request_path, URI.decode_query(conn.query_string)})
      respond(conn, 200, %{"items" => [%{"metadata" => %{"name" => conn.request_path}}]})
    end)

    selector = %{"labelSelector" => "app.kubernetes.io/managed-by=ehos-operator"}

    for {kind, path, query} <- [
          {:nodes, "/api/v1/nodes", %{}},
          {:node_metrics, "/apis/metrics.k8s.io/v1beta1/nodes", %{}},
          {:quotas, "/api/v1/resourcequotas", selector},
          {:pod_metrics, "/apis/metrics.k8s.io/v1beta1/pods", selector}
        ] do
      assert Kubernetes.list(kind) == {:ok, [%{"metadata" => %{"name" => path}}]}
      assert_received {"GET", ^path, ^query}
    end
  end

  test "answers the API server's refusal and an unavailable metrics API as errors", context do
    serve(context, fn conn ->
      case conn.request_path do
        "/api/v1/nodes" -> status(conn, 403, "Forbidden", "nodes is forbidden")
        _metrics -> status(conn, 503, "ServiceUnavailable", "the server is currently unable")
      end
    end)

    assert Kubernetes.list(:nodes) == {:error, {:forbidden, "nodes is forbidden"}}
    assert {:error, _unavailable} = Kubernetes.list(:node_metrics)
  end

  test "answers an error where the cluster has no metrics API at all", context do
    serve(context, fn conn -> respond(conn, 200, %{"items" => []}) end,
      without: ["metrics.k8s.io/v1beta1"]
    )

    assert {:error, _absent} = Kubernetes.list(:node_metrics)
    assert {:error, _absent} = Kubernetes.list(:pod_metrics)
    assert Kubernetes.list(:nodes) == {:ok, []}
  end

  test "answers :not_configured without a connection" do
    previous = Application.get_env(:ehos, Ehos.Environments.Cluster)
    Application.delete_env(:ehos, Ehos.Environments.Cluster)

    on_exit(fn ->
      if previous, do: Application.put_env(:ehos, Ehos.Environments.Cluster, previous)
    end)

    assert Kubernetes.list(:nodes) == {:error, :not_configured}
  end
end
