defmodule Ehos.Environments.ClusterTest do
  # D-55: the governance plane writes EhosEnvironment objects in ehos-system and reads back what the
  # operator reported, over HTTPS against a fake API server.
  use ExUnit.Case, async: true, group: :kubernetes_api
  use Hammox.Protect, module: Ehos.Environments.ClusterImpl, behaviour: Ehos.Environments.Cluster

  import Ehos.FakeKubernetes, only: [respond: 3, status: 4]
  import Plug.Conn, only: [get_req_header: 2]

  alias Ehos.Environments.Cluster
  alias Ehos.Environments.Environment
  alias Ehos.FakeKubernetes

  @moduletag :tmp_dir
  @moduletag evidence: "D-55"

  # The fake API server is reached through the Kubernetes client itself.
  setup do
    Hammox.stub_with(Ehos.Cluster.ClientMock, Ehos.Cluster.ClientImpl)
    :ok
  end

  @path "/apis/ehos.empowered.house/v1alpha1/namespaces/ehos-system/ehosenvironments"

  defp serve(%{tmp_dir: dir}, handler) do
    %{kubeconfig: path} = FakeKubernetes.start!(dir, handler)
    mock_conn({:kubeconfig, path, "fake"})
  end

  defp object(name, conditions, extra \\ %{}) do
    %{
      "metadata" => Map.merge(%{"name" => name, "namespace" => "ehos-system"}, extra),
      "spec" => %{"type" => "production"},
      "status" => %{"conditions" => conditions}
    }
  end

  test "writes the environment's object with server-side apply, as the governance plane",
       context do
    test = self()

    serve(context, fn conn ->
      send(
        test,
        {conn.method, conn.request_path, conn.query_string, conn.assigns.body,
         get_req_header(conn, "content-type")}
      )

      respond(conn, 200, conn.assigns.body)
    end)

    assert apply_environment(%Environment{name: "production-eu", type: :production}) ==
             :ok

    assert_received {"PATCH", path, query, body, ["application/apply-patch+yaml"]}
    assert path == @path <> "/production-eu"
    assert URI.decode_query(query) == %{"fieldManager" => "ehos-governance", "force" => "true"}

    assert body == %{
             "apiVersion" => "ehos.empowered.house/v1alpha1",
             "kind" => "EhosEnvironment",
             "metadata" => %{"name" => "production-eu", "namespace" => "ehos-system"},
             "spec" => %{"type" => "production"}
           }
  end

  @tag evidence: "D-98"
  test "writes an environment's own quota and limits, and only what it names",
       context do
    test = self()

    serve(context, fn conn ->
      send(test, {:body, conn.assigns.body})
      respond(conn, 200, conn.assigns.body)
    end)

    limits = [
      %{
        "type" => "Container",
        "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
        "default" => %{"memory" => "256Mi"},
        "max" => %{"memory" => "1Gi"}
      }
    ]

    assert apply_environment(%Environment{
             name: "ledger-pr-1",
             type: :ephemeral,
             quota: %{"pods" => "6"},
             limits: limits
           }) == :ok

    assert_received {:body, %{"spec" => spec}}
    assert spec == %{"type" => "ephemeral", "quota" => %{"pods" => "6"}, "limits" => limits}

    # One made before D-98 has neither, and gets the chart's ephemeral ones.
    assert apply_environment(%Environment{name: "old", type: :ephemeral}) == :ok
    assert_received {:body, %{"spec" => %{"type" => "ephemeral"} = spec}}
    refute Map.has_key?(spec, "quota")

    # D-143: a production environment's own, as it names them, and none once it is cleared.
    assert apply_environment(%Environment{
             name: "eu",
             type: :production,
             quota: %{"pods" => "8"}
           }) == :ok

    assert_received {:body, %{"spec" => spec}}
    assert spec == %{"type" => "production", "quota" => %{"pods" => "8"}}

    assert apply_environment(%Environment{name: "eu", type: :production}) == :ok
    assert_received {:body, %{"spec" => %{"type" => "production"} = spec}}
    assert spec == %{"type" => "production"}
  end

  test "deletes the object, and one that is gone already is no error", context do
    serve(context, fn
      %{path_info: [_, _, _, _, _, _, "gone"]} = conn -> status(conn, 404, "NotFound", "gone")
      %{path_info: [_, _, _, _, _, _, "busy"]} = conn -> status(conn, 403, "Forbidden", "no")
      conn -> respond(conn, 200, %{"kind" => "Status", "status" => "Success"})
    end)

    assert delete_environment("review-1") == :ok
    assert delete_environment("gone") == :ok
    assert delete_environment("busy") == {:error, {:forbidden, "no"}}
  end

  test "reads what the operator reported on one object, or on every one", context do
    ready = %{"type" => "Ready", "status" => "True", "reason" => "Realised", "message" => "ok"}

    failing = %{
      "type" => "Ready",
      "status" => "False",
      "reason" => "NotApplied",
      "message" => "no"
    }

    serve(context, fn
      %{method: "GET", path_info: [_, _, _, _, _, "ehosenvironments"]} = conn ->
        respond(conn, 200, %{
          "items" => [
            object("production", [ready]),
            object("review-1", [failing], %{"deletionTimestamp" => "2026-09-29T10:00:00Z"}),
            object("review-2", [])
          ]
        })

      %{path_info: [_, _, _, _, _, _, "missing"]} = conn ->
        status(conn, 404, "NotFound", "not found")

      %{method: "GET"} = conn ->
        respond(conn, 200, object("production", [%{"type" => "Other"}, ready]))
    end)

    assert environment_status("production") ==
             {:ok,
              %{
                type: "production",
                ready: true,
                reason: "Realised",
                message: "ok",
                clamped: nil,
                deleting: false
              }}

    assert environment_status("missing") == {:error, :not_found}

    assert {:ok, statuses} = environment_statuses()

    assert statuses["review-1"] == %{
             type: "production",
             ready: false,
             reason: "NotApplied",
             message: "no",
             clamped: nil,
             deleting: true
           }

    assert statuses["review-2"] == %{
             type: "production",
             ready: :unknown,
             reason: nil,
             message: nil,
             clamped: nil,
             deleting: false
           }
  end

  # D-143 (#1013): what the operator held to the ceiling, from its QuotaClamped condition.
  test "reads what the operator held to the ceiling" do
    ready = %{"type" => "Ready", "status" => "True", "reason" => "Realised"}

    clamped = %{
      "type" => "QuotaClamped",
      "status" => "True",
      "reason" => "AboveCeiling",
      "message" =>
        "Applied within the installation's ceiling: pods 30 is held to the ceiling's 20."
    }

    within = %{clamped | "status" => "False", "reason" => "WithinCeiling"}

    assert %{clamped: "Applied within" <> _} =
             Cluster.status(%{"status" => %{"conditions" => [ready, clamped]}})

    assert %{clamped: nil} =
             Cluster.status(%{"status" => %{"conditions" => [ready, within]}})
  end

  test "is refused when no connection is configured" do
    mock_conn(nil)

    assert environment_status("production") == {:error, :not_configured}
  end

  # A read answers with an object. A client that answers one with none, as it answers a write, is
  # refused rather than passed on.
  test "refuses the status of one object the client answers with no object" do
    mock_conn({:kubeconfig, "kubeconfig", "fake"})
    mock_connect()
    mock_run(:ok)

    assert environment_status("production") == {:error, :no_object}
  end

  test "refuses the statuses of every object the client answers with no list" do
    mock_conn({:kubeconfig, "kubeconfig", "fake"})
    mock_connect()

    for answer <- [:ok, {:ok, %{"kind" => "Status"}}] do
      mock_run(answer)
      assert environment_statuses() == {:error, :no_object}
    end
  end

  defp mock_conn(conn),
    do: Hammox.stub(Ehos.Environments.SettingsMock, :cluster_conn, fn -> conn end)

  defp mock_connect,
    do: Hammox.stub(Ehos.Cluster.ClientMock, :connect, fn _connection -> {:ok, %K8s.Conn{}} end)

  defp mock_run(result),
    do: Hammox.stub(Ehos.Cluster.ClientMock, :run, fn _conn, _operation, _timeout -> result end)
end
