defmodule Ehos.Deployments.Cluster.KubernetesTest do
  # D-55, D-65: the governance plane writes EhosApplication and EhosDeployment objects in
  # ehos-system, reads a deployment's spec back, and lists them all, over HTTPS against a fake API
  # server.
  #
  # Not async: the connection is read from the application's environment, which the tests set.
  use ExUnit.Case, async: false

  import Ehos.FakeKubernetes, only: [respond: 3, status: 4]
  import Plug.Conn, only: [get_req_header: 2]

  alias Ehos.Applications.EhosYaml
  alias Ehos.Deployments.Cluster
  alias Ehos.Deployments.Cluster.Kubernetes
  alias Ehos.FakeKubernetes

  @moduletag :tmp_dir
  @moduletag evidence: "D-55"

  @group "/apis/ehos.empowered.house/v1alpha1/namespaces/ehos-system"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @id "0b6b3a52-8d47-4d7e-a0a5-3c1d2b4e5f60"

  defp serve(%{tmp_dir: dir}, handler) do
    %{kubeconfig: path} = FakeKubernetes.start!(dir, handler)
    previous = Application.get_env(:ehos, Ehos.Environments.Cluster)
    Application.put_env(:ehos, Ehos.Environments.Cluster, conn: {:kubeconfig, path, "fake"})

    on_exit(fn ->
      if previous,
        do: Application.put_env(:ehos, Ehos.Environments.Cluster, previous),
        else: Application.delete_env(:ehos, Ehos.Environments.Cluster)
    end)
  end

  defp deployment do
    %{
      application: "ledger",
      environment: "production",
      image: @image,
      runtime: %EhosYaml{
        version: "ehos.yaml/v1",
        database: %EhosYaml.Database{engine: "postgres", migrate: ["/app/bin/migrate"]},
        serves: [%EhosYaml.Serve{name: "web", port: 4000, public: true}],
        health: %EhosYaml.Health{port: 4001, ready: "/health/ready", live: "/health/live"}
      },
      data: %{resource: "shared", schema: "ehos_ledger_production"},
      seed: nil
    }
  end

  defp recording(context) do
    test = self()

    serve(context, fn conn ->
      send(
        test,
        {conn.method, conn.request_path, conn.query_string, conn.assigns.body,
         get_req_header(conn, "content-type")}
      )

      respond(conn, 200, conn.assigns.body)
    end)
  end

  test "writes the application's object with server-side apply, as the governance plane",
       context do
    recording(context)

    assert Kubernetes.apply_application("ledger") == :ok

    assert_received {"PATCH", path, query, body, ["application/apply-patch+yaml"]}
    assert path == @group <> "/ehosapplications/ledger"
    assert URI.decode_query(query) == %{"fieldManager" => "ehos-governance", "force" => "true"}

    assert body == %{
             "apiVersion" => "ehos.empowered.house/v1alpha1",
             "kind" => "EhosApplication",
             "metadata" => %{"name" => "ledger", "namespace" => "ehos-system"},
             "spec" => %{"displayName" => "ledger"}
           }
  end

  test "writes the deployment's object, named <application>-<environment>, with its spec",
       context do
    recording(context)

    spec = Cluster.spec(deployment(), @id)
    assert Kubernetes.apply_deployment(spec) == :ok

    assert_received {"PATCH", path, _query, body, _type}
    assert path == @group <> "/ehosdeployments/ledger-production"
    # D-100: labelled with its application and environment, which an environment's namespace
    # waits for by, and with its schema, which the operator drops only when no other deployment
    # names it.
    assert body["metadata"] == %{
             "name" => "ledger-production",
             "namespace" => "ehos-system",
             "labels" => %{
               "ehos.empowered.house/application" => "ledger",
               "ehos.empowered.house/environment" => "production",
               "ehos.empowered.house/schema" => "ehos_ledger_production"
             }
           }

    assert body["spec"] == spec
    assert body["spec"]["deployment"] == @id
  end

  test "labels the object of a deployment without a database with no schema", context do
    recording(context)

    spec =
      %{deployment() | data: nil, runtime: %{deployment().runtime | database: nil}}
      |> Cluster.spec(@id)

    assert Kubernetes.apply_deployment(spec) == :ok

    assert_received {"PATCH", _path, _query, body, _type}
    refute Map.has_key?(body["metadata"]["labels"], "ehos.empowered.house/schema")
  end

  @tag evidence: "D-81"
  test "the spec has people only when the manifest's needs asks to read them" do
    refute Map.has_key?(Cluster.spec(deployment(), @id), "people")
    reading = put_in(deployment().runtime.people, :read)
    assert Cluster.spec(reading, @id)["people"] == "read"
  end

  @tag evidence: "D-143"
  test "the spec has compute only when the manifest's needs asks for it, with the keys it names" do
    refute Map.has_key?(Cluster.spec(deployment(), @id), "compute")

    both = put_in(deployment().runtime.compute, %EhosYaml.Compute{cpu: "250m", memory: "1Gi"})
    assert Cluster.spec(both, @id)["compute"] == %{"cpu" => "250m", "memory" => "1Gi"}

    memory = put_in(deployment().runtime.compute, %EhosYaml.Compute{memory: "768Mi"})
    assert Cluster.spec(memory, @id)["compute"] == %{"memory" => "768Mi"}
  end

  # D-69: what the operator keys a client key on, written only for a manifest declaring sign_in.
  test "the spec has signIn only when the manifest declares sign_in, its applications sorted" do
    refute Map.has_key?(Cluster.spec(deployment(), @id), "signIn")

    signing_in =
      put_in(deployment().runtime.sign_in, %EhosYaml.SignIn{applications: ["pages", "billing"]})

    assert Cluster.spec(signing_in, @id)["signIn"] == %{"applications" => ["billing", "pages"]}

    own = put_in(deployment().runtime.sign_in, %EhosYaml.SignIn{applications: []})
    assert Cluster.spec(own, @id)["signIn"] == %{"applications" => []}
  end

  test "lists every deployment's object in ehos-system, by name", context do
    test = self()

    serve(context, fn conn ->
      send(test, {conn.method, conn.request_path})

      respond(conn, 200, %{
        "kind" => "EhosDeploymentList",
        "items" => [
          %{"metadata" => %{"name" => "ledger-production"}, "status" => %{"image" => "a"}},
          %{"metadata" => %{"name" => "payroll-staging"}}
        ]
      })
    end)

    assert {:ok, objects} = Kubernetes.deployment_objects()
    assert Map.keys(objects) == ["ledger-production", "payroll-staging"]
    assert objects["ledger-production"]["status"] == %{"image" => "a"}
    assert_received {"GET", path}
    assert path == @group <> "/ehosdeployments"
  end

  test "reads a deployment's spec back, and says when there is none", context do
    serve(context, fn
      %{path_info: [_, _, _, _, _, _, "missing"]} = conn ->
        status(conn, 404, "NotFound", "missing")

      conn ->
        respond(conn, 200, %{
          "metadata" => %{"name" => "ledger-production"},
          "spec" => %{"a" => 1}
        })
    end)

    assert Kubernetes.deployment_spec("ledger-production") == {:ok, %{"a" => 1}}
    assert Kubernetes.deployment_spec("missing") == {:error, :not_found}
  end

  test "lists no deployment's object when the API server gives no items", context do
    serve(context, fn conn ->
      respond(conn, 200, %{"kind" => "EhosDeploymentList", "items" => nil})
    end)

    assert Kubernetes.deployment_objects() == {:ok, %{}}
  end

  test "says so when no connection is configured" do
    previous = Application.get_env(:ehos, Ehos.Environments.Cluster)
    Application.delete_env(:ehos, Ehos.Environments.Cluster)

    on_exit(fn ->
      if previous, do: Application.put_env(:ehos, Ehos.Environments.Cluster, previous)
    end)

    assert Kubernetes.apply_application("ledger") == {:error, :not_configured}
  end

  # D-100: a teardown deletes a deployment's object; one already gone is deleted already.
  test "deletes a deployment's object, and one already gone is no error", context do
    test = self()

    serve(context, fn conn ->
      send(test, {conn.method, conn.request_path})

      case conn.request_path do
        @group <> "/ehosdeployments/gone" -> status(conn, 404, "NotFound", "not found")
        _found -> respond(conn, 200, %{"kind" => "EhosDeployment"})
      end
    end)

    assert Kubernetes.delete_deployment("ledger-pr-1") == :ok
    assert_received {"DELETE", @group <> "/ehosdeployments/ledger-pr-1"}
    assert Kubernetes.delete_deployment("gone") == :ok
  end

  test "a deletion the API server refuses is its error", context do
    serve(context, fn conn -> status(conn, 403, "Forbidden", "no") end)
    assert {:error, _reason} = Kubernetes.delete_deployment("ledger-pr-1")
  end
end
