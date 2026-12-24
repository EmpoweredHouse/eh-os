defmodule Ehos.Deployments.ClusterTest do
  # D-55, D-65: the governance plane writes EhosApplication and EhosDeployment objects in
  # ehos-system, reads a deployment's spec back, and lists them all, over HTTPS against a fake API
  # server.
  use ExUnit.Case, async: true, group: :kubernetes_api
  use Hammox.Protect, module: Ehos.Deployments.ClusterImpl, behaviour: Ehos.Deployments.Cluster

  import Ehos.FakeKubernetes, only: [respond: 3, status: 4]
  import Plug.Conn, only: [get_req_header: 2]

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.Manifest.{Publication, PublishedField, Subscription}
  alias Ehos.Deployments.Cluster
  alias Ehos.FakeKubernetes

  @moduletag :tmp_dir
  @moduletag evidence: "D-55"

  # The fake API server is reached through the Kubernetes client itself.
  setup do
    Hammox.stub_with(Ehos.Cluster.ClientMock, Ehos.Cluster.ClientImpl)
    :ok
  end

  @group "/apis/ehos.empowered.house/v1alpha1/namespaces/ehos-system"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @id "0b6b3a52-8d47-4d7e-a0a5-3c1d2b4e5f60"

  defp serve(%{tmp_dir: dir}, handler) do
    %{kubeconfig: path} = FakeKubernetes.start!(dir, handler)
    mock_conn({:kubeconfig, path, "fake"})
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

    assert apply_application("ledger") == :ok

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

  # D-41, D-206 (#1918): the operator reads the events from the spec, never from the governance
  # plane, so the spec carries each publication's field names and each subscription's consumers.
  test "carries the events it publishes and subscribes to, sorted, and none when it names none" do
    events = %{
      publishes: [
        %Publication{
          name: "ledger.entry_recorded.v1",
          fields: [
            %PublishedField{name: "entry_id", type: "id"},
            %PublishedField{name: "amount", type: "decimal"}
          ]
        },
        %Publication{name: "ledger.entry_flagged.v1", fields: []}
      ],
      subscribes: [
        %Subscription{
          name: "billing.invoice_issued.v1",
          consumers: ["ledger.books:inbox:issued", "ledger.audit:inbox:issued"]
        }
      ]
    }

    spec = Cluster.spec(Map.merge(deployment(), events), @id)

    assert Map.take(spec, ["publishes", "subscribes"]) == %{
             "publishes" => [
               %{"name" => "ledger.entry_flagged.v1", "fields" => []},
               %{"name" => "ledger.entry_recorded.v1", "fields" => ["amount", "entry_id"]}
             ],
             "subscribes" => [
               %{
                 "name" => "billing.invoice_issued.v1",
                 "consumers" => ["ledger.audit:inbox:issued", "ledger.books:inbox:issued"]
               }
             ]
           }

    none = Cluster.spec(Map.merge(deployment(), %{publishes: [], subscribes: []}), @id)
    refute Map.has_key?(none, "publishes")
    refute Map.has_key?(none, "subscribes")
  end

  # D-226: since when each grant is in force, beside its engine consumer, in whole seconds rounded
  # up; the later of the grant's time and the object's, which the definition holds from moving
  # earlier.
  @tag evidence: "D-226"
  test "puts each grant's time beside its engine consumer, the object's when that is later" do
    event = "billing.invoice_issued.v1"
    books = "ledger.books:inbox:issued"
    audit = "ledger.audit:inbox:issued"
    flagged = "billing.invoice_flagged.v1"

    spec = %{
      "subscribes" => [
        %{"name" => event, "consumers" => [audit, books]},
        %{"name" => flagged, "consumers" => [books]}
      ]
    }

    grants = %{
      {event, books} => ~U[2026-12-13 10:00:00.250000Z],
      {event, audit} => ~U[2026-12-13 10:00:00.000000Z]
    }

    carried = %{
      "subscribes" => [
        %{
          "name" => event,
          "consumers" => [audit, books],
          "granted" => [
            %{"consumer" => audit, "since" => "2026-12-13T12:00:00+01:00"},
            %{"consumer" => books, "since" => "2026-12-13T09:00:00Z"}
          ]
        }
      ]
    }

    assert Cluster.put_granted(spec, grants, carried)["subscribes"] == [
             %{
               "name" => event,
               "consumers" => [audit, books],
               "granted" => [
                 %{"consumer" => audit, "since" => "2026-12-13T11:00:00Z"},
                 %{"consumer" => books, "since" => "2026-12-13T10:00:01Z"}
               ]
             },
             %{"name" => flagged, "consumers" => [books]}
           ]

    assert Cluster.put_granted(spec, %{}, nil) == spec
    assert Cluster.put_granted(%{"image" => "x"}, grants, nil) == %{"image" => "x"}
  end

  test "writes the deployment's object, named <application>-<environment>, with its spec",
       context do
    recording(context)

    spec = Cluster.spec(deployment(), @id)
    assert apply_deployment(spec) == :ok

    assert_received {"PATCH", path, _query, body, _type}
    assert path == @group <> "/ehosdeployments/ledger-production"
    # D-100: labelled with its application and environment, which an environment's namespace
    # waits for by, and with its schema, which the operator drops only when no other deployment
    # names it; D-196: and with its resource, whose check the deployments' places hold. #2477:
    # annotated with what the governance plane wrote.
    assert body["metadata"] == %{
             "name" => "ledger-production",
             "namespace" => "ehos-system",
             "labels" => %{
               "ehos.empowered.house/application" => "ledger",
               "ehos.empowered.house/environment" => "production",
               "ehos.empowered.house/resource" => "shared",
               "ehos.empowered.house/schema" => "ehos_ledger_production"
             },
             "annotations" => %{"ehos.empowered.house/written" => Cluster.written(spec)}
           }

    assert body["spec"] == spec
    assert body["spec"]["deployment"] == @id
  end

  # #2477: the same fields give the same digest, whatever the order of their keys; another value
  # gives another, and a field it does not compare changes nothing.
  test "takes a digest of what a spec adds to its decision" do
    spec = %{"deployment" => @id, "subscribes" => [%{"name" => "a", "consumers" => ["b"]}]}
    reordered = Map.new(Enum.reverse(Map.to_list(spec)))

    assert Cluster.written(spec) =~ ~r/\A[0-9a-f]{64}\z/
    assert Cluster.written(reordered) == Cluster.written(spec)
    assert Cluster.written(Map.put(spec, "image", "x")) == Cluster.written(spec)
    refute Cluster.written(put_in(spec, ["subscribes"], [])) == Cluster.written(spec)
  end

  test "labels the object of a deployment without a database with no schema", context do
    recording(context)

    spec =
      %{deployment() | data: nil, runtime: %{deployment().runtime | database: nil}}
      |> Cluster.spec(@id)

    assert apply_deployment(spec) == :ok

    assert_received {"PATCH", _path, _query, body, _type}
    refute Map.has_key?(body["metadata"]["labels"], "ehos.empowered.house/schema")
  end

  @tag evidence: "D-81"
  test "the spec has people only when the manifest's needs asks to read them" do
    refute Map.has_key?(Cluster.spec(deployment(), @id), "people")
    reading = put_in(deployment().runtime.people, :read)
    assert Cluster.spec(reading, @id)["people"] == "read"
    refute Map.has_key?(Cluster.spec(reading, @id), "peopleAccess")
  end

  @tag evidence: "D-259"
  test "the spec has peopleAccess, beside people, only when the needs ask in parts" do
    for {asked, access} <- [
          {%EhosYaml.People{list: :application}, %{"list" => "application"}},
          {%EhosYaml.People{list: :company, capabilities: :check},
           %{"list" => "company", "capabilities" => "check"}}
        ] do
      spec = Cluster.spec(put_in(deployment().runtime.people, asked), @id)
      assert {spec["people"], spec["peopleAccess"]} == {"read", access}
    end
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

    assert {:ok, objects} = deployment_objects()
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

    assert deployment_spec("ledger-production") == {:ok, %{"a" => 1}}
    assert deployment_spec("missing") == {:error, :not_found}
  end

  # D-170: why a deployment waits, which the console says.
  test "reads a deployment's DataReady condition, nil without one, and says when there is none",
       context do
    serve(context, fn
      %{path_info: [_, _, _, _, _, _, "missing"]} = conn ->
        status(conn, 404, "NotFound", "missing")

      %{path_info: [_, _, _, _, _, _, "new"]} = conn ->
        respond(conn, 200, %{"metadata" => %{"name" => "new"}})

      conn ->
        respond(conn, 200, %{
          "metadata" => %{"name" => "ledger-production"},
          "status" => %{
            "conditions" => [
              %{"type" => "Ready", "status" => "False"},
              %{"type" => "DataReady", "status" => "False", "reason" => "ResourceNotFit"}
            ]
          }
        })
    end)

    assert {:ok, %{"reason" => "ResourceNotFit"}} = deployment_data_ready("ledger-production")
    assert deployment_data_ready("new") == {:ok, nil}
    assert deployment_data_ready("missing") == {:error, :not_found}
  end

  test "lists no deployment's object when the API server gives no items", context do
    serve(context, fn conn ->
      respond(conn, 200, %{"kind" => "EhosDeploymentList", "items" => nil})
    end)

    assert deployment_objects() == {:ok, %{}}
  end

  test "says so when no connection is configured" do
    mock_conn(nil)

    assert apply_application("ledger") == {:error, :not_configured}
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

    assert delete_deployment("ledger-pr-1") == :ok
    assert_received {"DELETE", @group <> "/ehosdeployments/ledger-pr-1"}
    assert delete_deployment("gone") == :ok
  end

  test "a deletion the API server refuses is its error", context do
    serve(context, fn conn -> status(conn, 403, "Forbidden", "no") end)
    assert delete_deployment("ledger-pr-1") == {:error, {:forbidden, "no"}}
  end

  defp mock_conn(conn),
    do: Hammox.stub(Ehos.Environments.SettingsMock, :cluster_conn, fn -> conn end)
end
