defmodule Ehos.Installation.ClusterTest do
  # D-90: the governance plane lists the nodes, the quotas and the metrics API, each with one
  # `list`, and narrows the quotas and pods to what the operator made, over HTTPS against a fake
  # API server.
  use ExUnit.Case, async: true, group: :kubernetes_api
  use Hammox.Protect, module: Ehos.Installation.ClusterImpl, behaviour: Ehos.Installation.Cluster

  import Ehos.FakeKubernetes, only: [respond: 3, status: 4]

  alias Ehos.FakeKubernetes

  @moduletag :tmp_dir
  @moduletag evidence: "D-90"

  defp serve(%{tmp_dir: dir}, handler, opts \\ []) do
    %{kubeconfig: path} = FakeKubernetes.start!(dir, handler, opts)
    mock_conn({:kubeconfig, path, "fake"})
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
      assert list(kind) == {:ok, [%{"metadata" => %{"name" => path}}]}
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

    assert list(:nodes) == {:error, {:forbidden, "nodes is forbidden"}}

    assert list(:node_metrics) ==
             {:error,
              %K8s.Client.APIError{
                message: "the server is currently unable",
                reason: "ServiceUnavailable"
              }}
  end

  test "answers an error where the cluster has no metrics API at all", context do
    serve(context, fn conn -> respond(conn, 200, %{"items" => []}) end,
      without: ["metrics.k8s.io/v1beta1"]
    )

    assert list(:node_metrics) ==
             {:error,
              %K8s.Discovery.Error{message: "Unsupported Kubernetes resource: \"NodeMetrics\""}}

    assert list(:pod_metrics) ==
             {:error,
              %K8s.Discovery.Error{message: "Unsupported Kubernetes resource: \"PodMetrics\""}}

    assert list(:nodes) == {:ok, []}
  end

  test "answers :not_configured without a connection" do
    mock_conn(nil)

    assert list(:nodes) == {:error, :not_configured}
  end

  defp mock_conn(conn),
    do: Hammox.stub(Ehos.Environments.SettingsMock, :cluster_conn, fn -> conn end)
end
