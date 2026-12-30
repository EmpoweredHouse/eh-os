defmodule EhosWeb.BuildAssistantTest do
  # D-214 (#2041): an application's build carries its assistant document, `ehos.assistant.json`,
  # named by an `ehos.bundle/v3` index and sent as the part `assistant` after the graph documents;
  # EHOS reads it as a deployment's and keeps it with the build, and a deployment of the build
  # carries it. A utility service's build carries none.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AssistantFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Ehos.ResourcesFixtures
  import Ecto.Query, only: [from: 2]
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Builds.Build
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Repo

  @moduletag evidence: "D-214"
  @moduletag :capture_log

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/acme/ledger@sha256:" <> String.duplicate("a", 64)
  @boundary "ehos-build-boundary"

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    name = "ledger-#{System.unique_integer([:positive])}"
    manifest = @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2(name)
    {:ok, _version, :created} = Applications.submit_manifest(admin, Jason.encode!(manifest))

    %{
      administrator: administrator,
      admin: admin,
      name: name,
      manifest: Jason.encode!(manifest),
      assistant: bytes([{"#{name}.flag_entry", "command"}])
    }
  end

  defp credential(person) do
    {:ok, %{token: token}} = ehos_credential(person)
    token
  end

  defp sha256(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  defp file(path, bytes),
    do: %{"path" => path, "bytes" => byte_size(bytes), "sha256" => sha256(bytes)}

  # The parts of a registration, the assistant document last; `named` is what the index names,
  # and `trailing` any parts after it.
  defp parts(c, opts \\ []) do
    sent = Keyword.get(opts, :sent, c.assistant)
    named = Keyword.get(opts, :named, c.assistant)
    manifest = Keyword.get(opts, :manifest, c.manifest)

    index =
      %{
        "schema" => Keyword.get(opts, :schema, "ehos.bundle/v3"),
        "manifest" => file("ehos.manifest.json", manifest),
        "graph" => []
      }
      |> then(
        &if(named, do: Map.put(&1, "assistant", file("ehos.assistant.json", named)), else: &1)
      )

    [
      {"build", Jason.encode!(%{"image" => @image})},
      {"bundle", Jason.encode!(index)},
      {"manifest", manifest}
    ] ++ if(sent, do: [{"assistant", sent}], else: []) ++ Keyword.get(opts, :trailing, [])
  end

  defp register(c, parts, name \\ nil) do
    body =
      Enum.map_join(parts, fn {part, bytes} ->
        "--#{@boundary}\r\ncontent-disposition: form-data; name=\"#{part}\"\r\n\r\n#{bytes}\r\n"
      end) <> "--#{@boundary}--\r\n"

    build_conn()
    |> put_req_header("authorization", "Bearer #{credential(c.administrator)}")
    |> put_req_header("content-type", "multipart/form-data; boundary=#{@boundary}")
    |> post("/api/v1/applications/#{name || c.name}/builds", body)
  end

  test "an application's build keeps its assistant document, and its deployment carries it", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    assert %{"build" => %{"id" => id}} = c |> register(parts(c)) |> json_response(201)

    build = Repo.get!(Build, id)
    assert Ehos.Assistants.document(build.assistant_document_id) == Jason.decode!(c.assistant)

    environment = environment_fixture()
    default_binding_fixture(environment, resource_fixture(serves: :non_production))

    assert {:ok, deployment} = Deployments.deploy_build(c.admin, environment, c.name, {:id, id})

    assert Repo.get!(Deployment, deployment.id).assistant_document_id ==
             build.assistant_document_id

    assert Deployments.assistant_document_in_force(deployment.application_id, environment.id) ==
             Jason.decode!(c.assistant)
  end

  test "a deployment of a build that opens more than the one in force needs register", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    environment = environment_fixture()
    default_binding_fixture(environment, resource_fixture(serves: :non_production))
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    operator = Scope.for_person(operator)

    assert %{"build" => %{"id" => narrow}} = c |> register(parts(c)) |> json_response(201)
    assert {:ok, _first} = Deployments.deploy_build(c.admin, environment, c.name, {:id, narrow})

    wide = bytes([{"#{c.name}.flag_entry", "command"}, {"#{c.name}.record_entry", "command"}])

    assert %{"build" => %{"id" => wider}} =
             c |> register(parts(c, sent: wide, named: wide)) |> json_response(201)

    assert Deployments.deploy_build(operator, environment, c.name, {:id, wider}) ==
             {:error, :forbidden}

    assert [%Ehos.Audit.Event{details: %{"opens_to_assistants" => [opened]}}] =
             Repo.all(
               from e in Ehos.Audit.Event,
                 where: e.action == "deployment.deploy" and e.outcome == :refused
             )

    assert opened == "#{c.name}.record_entry"

    assert {:ok, _same} = Deployments.deploy_build(operator, environment, c.name, {:id, narrow})
  end

  test "a build without one keeps none, under either version of the index", c do
    for schema <- ["ehos.bundle/v3", "ehos.bundle/v2"] do
      assert %{"build" => %{"id" => id}} =
               c
               |> register(parts(c, schema: schema, sent: nil, named: nil))
               |> json_response(201)

      assert Repo.get!(Build, id).assistant_document_id == nil
    end
  end

  test "a document that is not the one the index names, or that it does not name, is refused",
       c do
    assert %{
             "reasons" => ["assistant: is not the one bundle.json names, by its size and SHA-256"]
           } =
             c |> register(parts(c, sent: c.assistant <> " ")) |> json_response(422)

    assert %{"reasons" => ["assistant: bundle.json names ehos.assistant.json, and none was sent"]} =
             c |> register(parts(c, sent: nil)) |> json_response(422)

    assert %{"reasons" => ["assistant: was sent, and bundle.json names no assistant document"]} =
             c |> register(parts(c, named: nil)) |> json_response(422)
  end

  test "a document EHOS refuses refuses the build, with its reasons", c do
    refused = bytes([{"#{c.name}.burn", "command"}])

    assert %{"reasons" => [reason]} =
             c |> register(parts(c, sent: refused, named: refused)) |> json_response(422)

    assert reason ==
             "assistant document: /capabilities/0: #{c.name}.burn is not a capability the " <>
               "manifest offers"

    refute Repo.exists?(Build)
  end

  test "a part after the assistant document but openapi is refused, and so is one before it", c do
    assert json_response(register(c, parts(c, trailing: [{"graph", "{}"}])), 422)["message"] ==
             "A build's body ends with its part assistant."

    openapi_first =
      parts(c, sent: nil) ++ [{"openapi", "openapi: 3.1.0"}, {"assistant", c.assistant}]

    assert json_response(register(c, openapi_first), 422)["message"] ==
             "A build's body ends with its part openapi."
  end

  test "a document past 1 MiB is refused before it is read", c do
    large = String.duplicate(" ", 1_048_577)
    conn = register(c, parts(c, sent: large, named: large))
    assert json_response(conn, 413)["error"] == "too_large"
  end

  @tag evidence: "D-EI"
  test "a build whose bundle.json names an export document is refused, not kept without it", c do
    export = Ehos.EiExportFixtures.export_bytes()

    index = %{
      "schema" => "ehos.bundle/v4",
      "manifest" => file("ehos.manifest.json", c.manifest),
      "graph" => [],
      "ei_export" => file("ei_export.json", export)
    }

    parts = [
      {"build", Jason.encode!(%{"image" => @image})},
      {"bundle", Jason.encode!(index)},
      {"manifest", c.manifest}
    ]

    assert %{
             "reasons" => [
               "ei_export: a build keeps no export document; register the build with a " <>
                 "bundle.json that names none, or deploy the bundle's files with it"
             ]
           } = c |> register(parts) |> json_response(422)
  end

  test "a utility service's build carries none", c do
    name = "invoice-pdf-#{System.unique_integer([:positive])}"

    service =
      Jason.encode!(%{
        "schema" => "ehos.manifest/v9",
        "ehos_yaml" => "ehos.yaml/v8",
        "kind" => "service",
        "application" => name,
        "serves" => [%{"name" => "http", "port" => 8080}],
        "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
      })

    {:ok, _version, :created} = Applications.submit_manifest(c.admin, service)

    assert %{"reasons" => ["assistant: a utility service's build carries no assistant document"]} =
             c |> register(parts(c, manifest: service), name) |> json_response(422)
  end
end
