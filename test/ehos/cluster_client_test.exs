defmodule Ehos.ClusterClientTest do
  # EHOS's calls to the Kubernetes API, over HTTPS against a fake API server: every call answers in
  # time, the API server's reasons become ones a caller acts on, and nothing the client does can take
  # its caller down (D-55).
  use ExUnit.Case, async: true, group: :kubernetes_api
  use Hammox.Protect, module: Ehos.Cluster.ClientImpl, behaviour: Ehos.Cluster.Client

  import Ehos.FakeKubernetes, only: [respond: 3, status: 4]

  alias Ehos.FakeKubernetes

  @moduletag :tmp_dir
  @moduletag evidence: "D-55"

  defp serve(%{tmp_dir: dir}, handler) do
    %{kubeconfig: path} = FakeKubernetes.start!(dir, handler)
    {:ok, conn} = connect({:kubeconfig, path, "fake"})
    conn
  end

  defp namespace(name), do: K8s.Client.get("v1", "Namespace", name: name)

  describe "connect/1" do
    # k8s raises naming the value it could not read.
    test "refuses a kubeconfig it cannot read, naming the file and the kind of failure",
         %{tmp_dir: dir} do
      path = Path.join(dir, "kubeconfig")
      File.write!(path, "contexts: a-token-value\n")

      assert connect({:kubeconfig, path, "fake"}) ==
               {:error,
                "cannot connect to Kubernetes through #{path}, context fake: " <>
                  "the Kubernetes client failed with Protocol.UndefinedError"}
    end

    test "refuses a kubeconfig that is not YAML, with where it fails and not what is there",
         %{tmp_dir: dir} do
      path = Path.join(dir, "kubeconfig")
      File.write!(path, "a: 1\nb: *a-token-value\n")

      assert connect({:kubeconfig, path, "fake"}) ==
               {:error,
                "cannot connect to Kubernetes through #{path}, context fake: " <>
                  "the file is not valid YAML (line 2, column 4)"}
    end

    test "refuses a kubeconfig that is not there", %{tmp_dir: dir} do
      path = Path.join(dir, "missing")

      assert connect({:kubeconfig, path, "fake"}) ==
               {:error,
                "cannot connect to Kubernetes through #{path}, context fake: " <>
                  "the file cannot be opened"}
    end

    test "refuses a kubeconfig whose certificate data is not base64, in the client's words",
         %{tmp_dir: dir} do
      path = Path.join(dir, "kubeconfig")

      File.write!(path, """
      clusters: [{name: c, cluster: {server: "https://127.0.0.1:1", certificate-authority-data: "!"}}]
      contexts: [{name: fake, context: {cluster: c, user: u}}]
      users: [{name: u, user: {token: t}}]
      """)

      assert connect({:kubeconfig, path, "fake"}) ==
               {:error,
                "cannot connect to Kubernetes through #{path}, context fake: Invalid Base64"}
    end

    test "refuses a context the kubeconfig does not have", context do
      %{kubeconfig: path} = FakeKubernetes.start!(context.tmp_dir, &respond(&1, 200, %{}))

      assert connect({:kubeconfig, path, "other"}) ==
               {:error,
                "cannot connect to Kubernetes through #{path}, context other: " <>
                  "the file has no such context"}
    end

    test "refuses a context whose user the kubeconfig does not have, never saying the user",
         %{tmp_dir: dir} do
      path = Path.join(dir, "kubeconfig")

      File.write!(path, """
      clusters: [{name: c, cluster: {server: "https://127.0.0.1:1"}}]
      contexts: [{name: fake, context: {cluster: c, user: a-token-value}}]
      users: []
      """)

      assert connect({:kubeconfig, path, "fake"}) ==
               {:error,
                "cannot connect to Kubernetes through #{path}, context fake: " <>
                  "the file has no user that the context names"}
    end
  end

  describe "read/3 and run/3" do
    test "a read answers with the object, and a write with :ok", context do
      conn =
        serve(context, fn
          %{method: "GET"} = conn -> respond(conn, 200, %{"metadata" => %{"name" => "a"}})
          %{method: "DELETE"} = conn -> respond(conn, 200, %{"kind" => "Status"})
        end)

      assert read(conn, namespace("a"), 5_000) == {:ok, %{"metadata" => %{"name" => "a"}}}
      assert run(conn, K8s.Client.delete("v1", "Namespace", name: "a"), 5_000) == :ok
    end

    # A read that came back as :ok, as a write does, would pass a caller's `with` unseen.
    test "refuses a write sent as a read, and a read sent as a write, naming only the verb",
         context do
      test = self()

      conn =
        serve(context, fn conn ->
          send(test, {:request, conn.method})
          respond(conn, 200, %{})
        end)

      assert_raise ArgumentError, "read/3 takes a get or a list, not :delete", fn ->
        read(conn, K8s.Client.delete("v1", "Namespace", name: "a"), 5_000)
      end

      assert_raise ArgumentError, "run/3 takes a write, not :get", fn ->
        run(conn, namespace("a"), 5_000)
      end

      assert_raise ArgumentError, "run/3 takes a write, not :watch", fn ->
        run(conn, K8s.Client.watch("v1", "Namespace", namespace: "a"), 5_000)
      end

      refute_received {:request, _method}
    end

    test "turns the API server's reasons into ones a caller acts on", context do
      conn =
        serve(context, fn conn ->
          case conn.path_info do
            [_, _, _, "missing"] -> status(conn, 404, "NotFound", "not found")
            [_, _, _, "taken"] -> status(conn, 409, "AlreadyExists", "exists")
            [_, _, _, "stale"] -> status(conn, 409, "Conflict", "modified")
            [_, _, _, "refused"] -> status(conn, 403, "Forbidden", "denied request: no")
            [_, _, _, "invalid"] -> status(conn, 422, "Invalid", "spec: bad")
            [_, _, _, "broken"] -> status(conn, 500, "InternalError", "boom")
          end
        end)

      read = &read(conn, namespace(&1), 5_000)

      assert read.("missing") == {:error, :not_found}
      assert read.("taken") == {:error, :already_exists}
      assert read.("stale") == {:error, :conflict}
      assert read.("refused") == {:error, {:forbidden, "denied request: no"}}
      assert read.("invalid") == {:error, {:invalid, "spec: bad"}}
      assert {:error, %K8s.Client.APIError{reason: "InternalError"}} = read.("broken")
    end

    test "answers :timeout when the API server does not answer in time", context do
      conn =
        serve(context, fn conn ->
          Process.sleep(1_000)
          respond(conn, 200, %{})
        end)

      assert read(conn, namespace("slow"), 200) == {:error, :timeout}
    end

    # The kernel completes the connection on the listening socket, and nothing answers the TLS
    # handshake. Without a connect timeout, `k8s` would hold its one connecting process for Mint's
    # 30 seconds, and this call would answer :timeout.
    test "answers a connection's timeout within its caller's time when the API server accepts and never answers",
         %{tmp_dir: dir} do
      {:ok, listener} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
      {:ok, port} = :inet.port(listener)
      {:ok, conn} = connect({:kubeconfig, FakeKubernetes.kubeconfig!(dir, port), "fake"})

      # Nothing was sent, so it is not the :timeout of a request a caller must confirm (#2088).
      assert {:error, reason} = read(conn, namespace("a"), 5_000)
      assert reason != :timeout

      assert Ehos.Cluster.describe(reason) ==
               "the Kubernetes API did not accept a connection in time"
    end

    test "ends the request when its caller is gone, leaving nothing waiting on the API",
         context do
      test = self()

      conn =
        serve(context, fn conn ->
          send(test, {:serving, self()})
          Process.sleep(:infinity)
          conn
        end)

      caller = spawn(fn -> read(conn, namespace("slow"), 60_000) end)
      assert_receive {:serving, _handler}, 5_000

      # The process read/3 monitors, and the one making the request, linked to it.
      {:monitors, [process: request]} = Process.info(caller, :monitors)
      {:links, [worker]} = Process.info(request, :links)
      watched = for pid <- [request, worker], do: {pid, Process.monitor(pid)}

      Process.exit(caller, :kill)

      for {pid, ref} <- watched do
        assert_receive {:DOWN, ^ref, :process, ^pid, _reason}, 5_000
      end
    end

    test "a client that exits is an error, and its caller carries on", context do
      conn = serve(context, fn conn -> respond(conn, 200, %{}) end)
      conn = %{conn | http_provider: Ehos.ExitingHTTPProvider}

      assert {:error, {:exit, _reason} = reason} = read(conn, namespace("a"), 5_000)
      assert Ehos.Cluster.describe(reason) =~ "the Kubernetes client stopped"
    end

    test "a client that raises is an error, and its caller carries on", context do
      conn = serve(context, fn conn -> respond(conn, 200, %{}) end)

      # A Deployment is a kind the fake API server does not serve, which k8s raises for.
      operation = K8s.Client.get("apps/v1", "Deployment", namespace: "a", name: "b")

      assert {:error, reason} = read(conn, operation, 5_000)
      assert is_binary(Ehos.Cluster.describe(reason))
    end
  end

  test "a list's items are its items, none when they come back null, and an error without them" do
    assert Ehos.Cluster.items({:ok, %{"items" => [%{"kind" => "Namespace"}]}}) ==
             {:ok, [%{"kind" => "Namespace"}]}

    assert Ehos.Cluster.items({:ok, %{"items" => nil}}) == {:ok, []}
    assert Ehos.Cluster.items({:ok, %{"kind" => "Status"}}) == {:error, :not_a_list}
    assert Ehos.Cluster.items({:error, :timeout}) == {:error, :timeout}

    assert Ehos.Cluster.describe(:not_a_list) ==
             "the Kubernetes API answered a list with no items"
  end

  test "an error of the cluster says what went wrong in words" do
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
  test "an error of the cluster never says the request, its token or its body" do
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
end
