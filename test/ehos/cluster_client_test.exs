defmodule Ehos.ClusterClientTest do
  # EHOS's calls to the Kubernetes API, over HTTPS against a fake API server: every call answers in
  # time, the API server's reasons become ones a caller acts on, and nothing the client does can take
  # its caller down (D-55).
  use ExUnit.Case, async: true

  import Ehos.FakeKubernetes, only: [respond: 3, status: 4]
  import Plug.Conn, only: [get_req_header: 2]

  alias Ehos.FakeKubernetes

  @moduletag :tmp_dir
  @moduletag evidence: "D-55"

  defp connect(%{tmp_dir: dir}, handler) do
    %{kubeconfig: path} = FakeKubernetes.start!(dir, handler)
    {:ok, conn} = Ehos.Cluster.connect({:kubeconfig, path, "fake"})
    conn
  end

  defp namespace(name), do: K8s.Client.get("v1", "Namespace", name: name)

  describe "run/3" do
    test "answers a get with the object, and a write with :ok", context do
      conn =
        connect(context, fn
          %{method: "GET"} = conn -> respond(conn, 200, %{"metadata" => %{"name" => "a"}})
          %{method: "DELETE"} = conn -> respond(conn, 200, %{"kind" => "Status"})
        end)

      assert {:ok, %{"metadata" => %{"name" => "a"}}} =
               Ehos.Cluster.run(conn, namespace("a"), 5_000)

      assert :ok =
               Ehos.Cluster.run(conn, K8s.Client.delete("v1", "Namespace", name: "a"), 5_000)
    end

    test "turns the API server's reasons into ones a caller acts on", context do
      conn =
        connect(context, fn conn ->
          case conn.path_info do
            [_, _, _, "missing"] -> status(conn, 404, "NotFound", "not found")
            [_, _, _, "taken"] -> status(conn, 409, "AlreadyExists", "exists")
            [_, _, _, "stale"] -> status(conn, 409, "Conflict", "modified")
            [_, _, _, "refused"] -> status(conn, 403, "Forbidden", "denied request: no")
            [_, _, _, "invalid"] -> status(conn, 422, "Invalid", "spec: bad")
            [_, _, _, "broken"] -> status(conn, 500, "InternalError", "boom")
          end
        end)

      run = &Ehos.Cluster.run(conn, namespace(&1), 5_000)

      assert run.("missing") == {:error, :not_found}
      assert run.("taken") == {:error, :already_exists}
      assert run.("stale") == {:error, :conflict}
      assert run.("refused") == {:error, {:forbidden, "denied request: no"}}
      assert run.("invalid") == {:error, {:invalid, "spec: bad"}}
      assert {:error, %K8s.Client.APIError{reason: "InternalError"}} = run.("broken")
    end

    test "answers :timeout when the API server does not answer in time", context do
      conn =
        connect(context, fn conn ->
          Process.sleep(1_000)
          respond(conn, 200, %{})
        end)

      assert Ehos.Cluster.run(conn, namespace("slow"), 200) == {:error, :timeout}
    end

    test "ends the request when its caller is gone, leaving nothing waiting on the API",
         context do
      test = self()

      conn =
        connect(context, fn conn ->
          send(test, {:serving, self()})
          Process.sleep(:infinity)
          conn
        end)

      caller = spawn(fn -> Ehos.Cluster.run(conn, namespace("slow"), 60_000) end)
      assert_receive {:serving, _handler}, 5_000

      # The process run/3 monitors, and the one making the request, linked to it.
      {:monitors, [process: request]} = Process.info(caller, :monitors)
      {:links, [worker]} = Process.info(request, :links)
      watched = for pid <- [request, worker], do: {pid, Process.monitor(pid)}

      Process.exit(caller, :kill)

      for {pid, ref} <- watched do
        assert_receive {:DOWN, ^ref, :process, ^pid, _reason}, 5_000
      end
    end

    test "returns what the client exits with, and its caller carries on", context do
      conn = connect(context, fn conn -> respond(conn, 200, %{}) end)
      conn = %{conn | http_provider: Ehos.ExitingHTTPProvider}

      assert {:error, {:exit, _reason} = reason} = Ehos.Cluster.run(conn, namespace("a"), 5_000)
      assert Ehos.Cluster.describe(reason) =~ "the Kubernetes client stopped"
    end

    test "returns what the client raises, and its caller carries on", context do
      conn = connect(context, fn conn -> respond(conn, 200, %{}) end)

      # A Deployment is a kind the fake API server does not serve, which k8s raises for.
      operation = K8s.Client.get("apps/v1", "Deployment", namespace: "a", name: "b")

      assert {:error, reason} = Ehos.Cluster.run(conn, operation, 5_000)
      assert is_binary(Ehos.Cluster.describe(reason))
    end
  end

  test "describe/1 says what went wrong in words" do
    assert Ehos.Cluster.describe({:forbidden, "no"}) == "no"
    assert Ehos.Cluster.describe({:invalid, "bad"}) == "bad"
    assert Ehos.Cluster.describe(:timeout) == "the Kubernetes API did not answer in time"
    assert Ehos.Cluster.describe(:conflict) == "conflict"
    assert Ehos.Cluster.describe(%K8s.Client.APIError{message: "boom"}) == "boom"
    assert Ehos.Cluster.describe({:exit, :badarg}) == "the Kubernetes client stopped: :badarg"
    assert Ehos.Cluster.describe({:other, 1}) == "{:other, 1}"
  end

  # A request that cannot be encoded, a password's invalid bytes for one, fails in a middleware
  # after the token is in its headers.
  test "describe/1 never says the request, its token or its body" do
    request = %K8s.Middleware.Request{
      headers: [Authorization: "Bearer the-operators-token"],
      body: %{"stringData" => %{"password" => "a-password"}}
    }

    error = %K8s.Middleware.Error{
      middleware: K8s.Middleware.Request.EncodeBody,
      request: request,
      error: %Jason.EncodeError{message: "invalid byte"}
    }

    stack = [{K8s.Client.Runner.Base, :run, [request], []}]

    for reason <- [
          error,
          request,
          {:exit, {:function_clause, stack}},
          {:exit, {%RuntimeError{message: "boom"}, stack}}
        ] do
      described = Ehos.Cluster.describe(reason)

      refute described =~ "the-operators-token", described
      refute described =~ "a-password", described
    end

    assert Ehos.Cluster.describe(error) ==
             "K8s.Middleware.Request.EncodeBody failed: invalid byte"

    assert Ehos.Cluster.describe({:exit, {%RuntimeError{message: "boom"}, stack}}) ==
             "the Kubernetes client stopped: boom"
  end

  describe "the operator's client" do
    alias Ehos.Operator.Kube.Client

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

      assert Client.create(conn, namespace) == :ok
      assert_received {"POST", "/api/v1/namespaces", _query, ^namespace, _type}

      assert Client.apply(conn, quota) == :ok

      assert_received {"PATCH", "/api/v1/namespaces/ehos-env-a/resourcequotas/q", query, ^quota,
                       ["application/apply-patch+yaml"]}

      assert URI.decode_query(query) == %{"fieldManager" => "ehos-operator", "force" => "true"}

      assert {:ok, %{"metadata" => %{"name" => "ehos-env-a"}}} =
               Client.get(conn, "v1", "Namespace", nil, "ehos-env-a")

      assert Client.delete(conn, "v1", "ResourceQuota", "ehos-env-a", "q") == :ok
      assert_received {"DELETE", "/api/v1/namespaces/ehos-env-a/resourcequotas/q", _, _, _}
    end

    test "lists nothing by an empty selector, which would match every object", context do
      test = self()

      conn =
        connect(context, fn conn ->
          send(test, {:requested, conn.request_path})
          respond(conn, 200, %{"items" => []})
        end)

      assert {:error, {:invalid, _message}} =
               Client.list(conn, "v1", "ResourceQuota", "ehos-env-a", %{})

      refute_received {:requested, "/api/v1/namespaces/ehos-env-a/resourcequotas"}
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
               Client.list(conn, "v1", "ResourceQuota", "ehos-env-a", labels)

      assert_received {"GET", "/api/v1/namespaces/ehos-env-a/resourcequotas", query}

      selector = URI.decode_query(query)["labelSelector"]

      assert selector |> String.split(",") |> Enum.sort() ==
               ["a=b", "app.kubernetes.io/managed-by=ehos-operator"]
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

      assert Client.merge(conn, database, %{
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

      assert Client.put_finalizers(conn, object, ["x/y"]) == {:error, :conflict}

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
  end
end
