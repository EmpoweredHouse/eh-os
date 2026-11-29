defmodule Ehos.Resources.ClusterTest do
  # D-170: the governance plane reads each EhosResource in ehos-system, over HTTPS against a fake
  # API server, and writes nothing.
  use ExUnit.Case, async: true, group: :kubernetes_api
  use Hammox.Protect, module: Ehos.Resources.ClusterImpl, behaviour: Ehos.Resources.Cluster

  import Ehos.FakeKubernetes, only: [respond: 3, status: 4]

  alias Ehos.FakeKubernetes

  @moduletag :tmp_dir
  @moduletag evidence: "D-170"

  setup do
    Hammox.stub_with(Ehos.Cluster.ClientMock, Ehos.Cluster.ClientImpl)
    :ok
  end

  @path "/apis/ehos.empowered.house/v1alpha1/namespaces/ehos-system/ehosresources"

  defp serve(%{tmp_dir: dir}, handler) do
    %{kubeconfig: path} = FakeKubernetes.start!(dir, handler)
    mock_conn({:kubeconfig, path, "fake"})
  end

  test "reads one resource's object by its name, and says when there is none", context do
    test = self()

    serve(context, fn
      %{request_path: @path <> "/missing"} = conn ->
        status(conn, 404, "NotFound", "missing")

      conn ->
        send(test, {conn.method, conn.request_path})
        respond(conn, 200, %{"metadata" => %{"name" => "billing-db"}, "status" => %{}})
    end)

    assert {:ok, %{"metadata" => %{"name" => "billing-db"}}} = resource_object("billing-db")
    assert_received {"GET", @path <> "/billing-db"}
    assert resource_object("missing") == {:error, :not_found}
  end

  test "lists every resource's object in ehos-system", context do
    serve(context, fn conn ->
      respond(conn, 200, %{
        "kind" => "EhosResourceList",
        "items" => [%{"metadata" => %{"name" => "billing-db"}}]
      })
    end)

    assert resource_objects() == {:ok, [%{"metadata" => %{"name" => "billing-db"}}]}
  end

  test "says so when no connection is configured" do
    mock_conn(nil)

    assert resource_objects() == {:error, :not_configured}
    assert resource_object("billing-db") == {:error, :not_configured}
  end

  defp mock_conn(conn),
    do: Hammox.stub(Ehos.Environments.SettingsMock, :cluster_conn, fn -> conn end)
end
