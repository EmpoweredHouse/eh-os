defmodule Ehos.Operator.KubeTest do
  # The operator's calls to the Kubernetes API, beyond bonny's, over HTTPS against a fake API
  # server, each held by Hammox to the types of `Ehos.Operator.Kube` (D-55, D-160).
  use ExUnit.Case, async: true, group: :kubernetes_api
  use Hammox.Protect, module: Ehos.Operator.KubeImpl, behaviour: Ehos.Operator.Kube

  # The protected `apply/2` is the behaviour's, not Kernel's.
  import Kernel, except: [apply: 2]
  import Ehos.FakeKubernetes, only: [respond: 3, status: 4]
  import Plug.Conn, only: [get_req_header: 2]

  alias Ehos.Cluster.ClientImpl
  alias Ehos.FakeKubernetes

  @moduletag :tmp_dir
  @moduletag evidence: "D-55"

  # The fake API server is reached through the Kubernetes client itself.
  setup do
    Hammox.stub_with(Ehos.Cluster.ClientMock, ClientImpl)
    :ok
  end

  test "creates, applies as the operator, gets and deletes", context do
    test = self()

    conn =
      connect(context, fn conn ->
        send(
          test,
          {conn.method, conn.request_path, conn.query_string, conn.assigns.body,
           get_req_header(conn, "content-type")}
        )

        case conn.method do
          "GET" -> respond(conn, 200, %{"metadata" => %{"name" => "ehos-env-a"}})
          _write -> respond(conn, 200, conn.assigns.body || %{})
        end
      end)

    namespace = %{
      "apiVersion" => "v1",
      "kind" => "Namespace",
      "metadata" => %{"name" => "ehos-env-a"}
    }

    quota = %{
      "apiVersion" => "v1",
      "kind" => "ResourceQuota",
      "metadata" => %{"name" => "q", "namespace" => "ehos-env-a"}
    }

    assert create(conn, namespace) == :ok
    assert_received {"POST", "/api/v1/namespaces", _query, ^namespace, _type}

    assert apply(conn, quota) == :ok

    assert_received {"PATCH", "/api/v1/namespaces/ehos-env-a/resourcequotas/q", query, ^quota,
                     ["application/apply-patch+yaml"]}

    assert URI.decode_query(query) == %{"fieldManager" => "ehos-operator", "force" => "true"}

    assert {:ok, %{"metadata" => %{"name" => "ehos-env-a"}}} =
             get(conn, "v1", "Namespace", nil, "ehos-env-a")

    assert delete(conn, "v1", "ResourceQuota", "ehos-env-a", "q") == :ok
    assert_received {"DELETE", "/api/v1/namespaces/ehos-env-a/resourcequotas/q", _, _, _}
  end

  test "lists nothing by an empty selector, which would match every object", context do
    test = self()

    conn =
      connect(context, fn conn ->
        send(test, {:requested, conn.request_path})
        respond(conn, 200, %{"items" => []})
      end)

    assert list(conn, "v1", "ResourceQuota", "ehos-env-a", %{}) ==
             {:error, {:invalid, "a list names at least one label"}}

    refute_received {:requested, "/api/v1/namespaces/ehos-env-a/resourcequotas"}
  end

  # D-172: a namespace read a while ago is deleted only while it is still that one.
  test "deletes an object only while its uid is the one given", context do
    test = self()

    conn =
      connect(context, fn conn ->
        send(test, {conn.method, conn.request_path, conn.assigns.body})

        status(
          conn,
          409,
          "Conflict",
          "Precondition failed: UID in precondition: a, UID in object meta: b"
        )
      end)

    assert delete_exact(conn, "v1", "Namespace", nil, "ehos-env-a", "a") == {:error, :conflict}

    assert_received {"DELETE", "/api/v1/namespaces/ehos-env-a", body}

    assert body == %{
             "apiVersion" => "v1",
             "kind" => "DeleteOptions",
             "propagationPolicy" => "Background",
             "preconditions" => %{"uid" => "a"}
           }
  end

  test "lists a kind's objects in a namespace by their labels", context do
    test = self()

    conn =
      connect(context, fn conn ->
        send(test, {conn.method, conn.request_path, conn.query_string})
        respond(conn, 200, %{"items" => [%{"metadata" => %{"name" => "s"}}]})
      end)

    labels = %{"app.kubernetes.io/managed-by" => "ehos-operator", "a" => "b"}

    assert {:ok, [%{"metadata" => %{"name" => "s"}}]} =
             list(conn, "v1", "ResourceQuota", "ehos-env-a", labels)

    assert_received {"GET", "/api/v1/namespaces/ehos-env-a/resourcequotas", query}

    selector = URI.decode_query(query)["labelSelector"]

    assert selector |> String.split(",") |> Enum.sort() ==
             ["a=b", "app.kubernetes.io/managed-by=ehos-operator"]
  end

  # D-170: the cluster's own addresses, which a range outside must not cover. #1649: a page at a
  # time, and only what the field selector matches.
  test "lists every object of a kind, in every namespace, a page at a time", context do
    test = self()

    conn =
      connect(context, fn conn ->
        query = URI.decode_query(conn.query_string)
        send(test, {conn.method, conn.request_path, query})

        case query["continue"] do
          nil ->
            respond(conn, 200, %{
              "metadata" => %{"continue" => "page-2"},
              "items" => [%{"metadata" => %{"name" => "p1"}}]
            })

          "page-2" ->
            respond(conn, 200, %{
              "metadata" => %{"continue" => ""},
              "items" => [%{"metadata" => %{"name" => "p2"}}]
            })
        end
      end)

    assert list_every(conn, "v1", "Pod", "status.phase!=Failed") ==
             {:ok, [%{"metadata" => %{"name" => "p1"}}, %{"metadata" => %{"name" => "p2"}}]}

    assert_received {"GET", "/api/v1/pods",
                     %{"limit" => "500", "fieldSelector" => "status.phase!=Failed"}}

    assert_received {"GET", "/api/v1/pods",
                     %{
                       "limit" => "500",
                       "fieldSelector" => "status.phase!=Failed",
                       "continue" => "page-2"
                     }}
  end

  test "lists every object of a kind with no field selector, and fails with a page that fails",
       context do
    test = self()

    conn =
      connect(context, fn conn ->
        query = URI.decode_query(conn.query_string)
        send(test, {:query, query})

        if query["continue"],
          do: respond(conn, 410, %{"kind" => "Status", "reason" => "Expired"}),
          else: respond(conn, 200, %{"metadata" => %{"continue" => "next"}, "items" => []})
      end)

    assert {:error, _reason} = list_every(conn, "v1", "Node", nil)
    assert_received {:query, %{"limit" => "500"} = first}
    refute Map.has_key?(first, "fieldSelector")
  end

  # D-170: a check Job's result is the last line of its pod's log, read up to a bound.
  test "reads a pod's log, at most the bytes it is given", context do
    test = self()

    conn =
      connect(context, fn conn ->
        send(test, {conn.method, conn.request_path, conn.query_string})

        conn
        |> Plug.Conn.put_resp_content_type("text/plain")
        |> Plug.Conn.send_resp(200, "starting\nehos-resource-check {}\n")
      end)

    assert log(conn, "ehos-data", "ehos-check-a-0", 1024) ==
             {:ok, "starting\nehos-resource-check {}\n"}

    assert_received {"GET", "/api/v1/namespaces/ehos-data/pods/ehos-check-a-0/log", query}
    assert URI.decode_query(query) == %{"limitBytes" => "1024"}
  end

  test "reads no log from an answer that is an object, or from a pod that is gone", context do
    conn =
      connect(context, fn conn ->
        case conn.request_path do
          "/api/v1/namespaces/ehos-data/pods/gone/log" -> status(conn, 404, "NotFound", "gone")
          _object -> respond(conn, 200, %{"kind" => "Status"})
        end
      end)

    assert log(conn, "ehos-data", "ehos-check-a-0", 1024) == {:error, :not_a_log}
    assert log(conn, "ehos-data", "gone", 1024) == {:error, :not_found}

    assert Ehos.Cluster.describe(:not_a_log) ==
             "the Kubernetes API answered a pod's log with an object"
  end

  test "merges changes with a patch that carries the object's version, a list replaced whole",
       context do
    test = self()

    conn =
      connect(context, fn conn ->
        send(test, {:patch, conn.request_path, conn.assigns.body})
        respond(conn, 200, %{})
      end)

    database = %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "Database",
      "metadata" => %{
        "name" => "shared-apps",
        "namespace" => "ehos-data",
        "resourceVersion" => "9"
      },
      "spec" => %{"schemas" => [%{"name" => "a"}]}
    }

    assert merge(conn, database, %{
             "spec" => %{"schemas" => [%{"name" => "a"}, %{"name" => "b"}]}
           }) ==
             :ok

    assert_received {:patch,
                     "/apis/postgresql.cnpg.io/v1/namespaces/ehos-data/databases/shared-apps",
                     body}

    assert body["metadata"]["resourceVersion"] == "9"
    assert body["spec"] == %{"schemas" => [%{"name" => "a"}, %{"name" => "b"}]}
  end

  test "sets finalizers with a merge patch that carries the object's version", context do
    test = self()

    conn =
      connect(context, fn conn ->
        send(
          test,
          {:patch, conn.request_path, conn.assigns.body, get_req_header(conn, "content-type")}
        )

        status(conn, 409, "Conflict", "the object has been modified")
      end)

    object = %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosEnvironment",
      "metadata" => %{"name" => "a", "namespace" => "ehos-system", "resourceVersion" => "41"},
      "spec" => %{"type" => "ephemeral"}
    }

    assert put_finalizers(conn, object, ["x/y"]) == {:error, :conflict}

    assert_received {:patch,
                     "/apis/ehos.empowered.house/v1alpha1/namespaces/ehos-system/ehosenvironments/a",
                     body, ["application/merge-patch+json"]}

    assert body["metadata"] == %{
             "name" => "a",
             "namespace" => "ehos-system",
             "resourceVersion" => "41",
             "finalizers" => ["x/y"]
           }

    refute Map.has_key?(body, "spec")
  end

  defp connect(%{tmp_dir: dir}, handler) do
    %{kubeconfig: path} = FakeKubernetes.start!(dir, handler)
    {:ok, conn} = ClientImpl.connect({:kubeconfig, path, "fake"})
    conn
  end
end
