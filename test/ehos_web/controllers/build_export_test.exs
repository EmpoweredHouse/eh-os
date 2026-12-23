defmodule EhosWeb.BuildExportTest do
  # D-EI: an application's build carries its export document, named by an `ehos.bundle/v4` index
  # and sent as the part `ei_export` after the assistant document; EHOS reads it as a deployment's
  # and keeps it with the build, and a deployment of the build carries it. A document EHOS refuses
  # refuses neither the build nor its deployment: the build keeps its reasons, and the export is
  # paused. A utility service's build carries none.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Ehos.EiExportFixtures
  import Ehos.ResourcesFixtures
  import Ecto.Query, only: [from: 2]
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Builds.Build
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.EiExport
  alias Ehos.Repo

  @moduletag evidence: "D-EI"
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
      export: export_bytes(export_document(%{"application" => name}))
    }
  end

  defp credential(person) do
    {:ok, %{token: token}} = ehos_credential(person)
    token
  end

  defp sha256(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  defp file(path, bytes),
    do: %{"path" => path, "bytes" => byte_size(bytes), "sha256" => sha256(bytes)}

  # The parts of a registration, the export document last; `named` is what the index names, and
  # `trailing` any parts after it.
  defp parts(c, opts \\ []) do
    sent = Keyword.get(opts, :sent, c.export)
    named = Keyword.get(opts, :named, c.export)
    manifest = Keyword.get(opts, :manifest, c.manifest)

    index =
      %{
        "schema" => "ehos.bundle/v4",
        "manifest" => file("ehos.manifest.json", manifest),
        "graph" => []
      }
      |> then(&if(named, do: Map.put(&1, "ei_export", file("ei_export.json", named)), else: &1))

    [
      {"build", Jason.encode!(%{"image" => @image})},
      {"bundle", Jason.encode!(index)},
      {"manifest", manifest}
    ] ++ if(sent, do: [{"ei_export", sent}], else: []) ++ Keyword.get(opts, :trailing, [])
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

  defp deploy_build(c, id) do
    environment = environment_fixture()
    default_binding_fixture(environment, resource_fixture(serves: :non_production))
    Deployments.deploy_build(c.admin, environment, c.name, {:id, id})
  end

  test "an application's build keeps its export document, and its deployment carries it", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    assert %{"build" => %{"id" => id, "ei_export" => %{"state" => "exported", "reasons" => []}}} =
             c |> register(parts(c)) |> json_response(201)

    build = Repo.get!(Build, id)
    assert EiExport.document(build.ei_export_document_id) == Jason.decode!(c.export)
    assert build.ei_export_refusal == nil

    assert {:ok, deployment} = deploy_build(c, id)
    kept = Repo.get!(Deployment, deployment.id)
    assert kept.ei_export_document_id == build.ei_export_document_id
    assert EiExport.export_state(kept) == {:exported, build.ei_export_document_id}
  end

  test "a document EHOS refuses refuses neither the build nor its deployment: both pause", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    refused = export_bytes(export_document(%{"application" => "another"}))

    assert %{
             "build" => %{
               "id" => id,
               "ei_export" => %{"state" => "paused", "reasons" => [reason]}
             }
           } =
             c |> register(parts(c, sent: refused, named: refused)) |> json_response(201)

    assert reason =~ "export document: /application"

    build = Repo.get!(Build, id)
    assert build.ei_export_document_id == nil
    assert build.ei_export_refusal == [reason]

    assert [%Ehos.Audit.Event{outcome: :allowed, details: %{"ei_export_refusal" => [^reason]}}] =
             Repo.all(from e in Ehos.Audit.Event, where: e.action == "build.register")

    assert {:ok, deployment} = deploy_build(c, id)
    kept = Repo.get!(Deployment, deployment.id)
    assert EiExport.export_state(kept) == {:paused, [reason]}

    assert [%Ehos.Audit.Event{details: %{"ei_export_refusal" => [^reason]}}] =
             Repo.all(
               from e in Ehos.Audit.Event,
                 where: e.action == "deployment.deploy" and e.outcome == :allowed
             )
  end

  test "a build without one keeps none, and its deployment exports nothing", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    assert %{"build" => %{"id" => id, "ei_export" => %{"state" => "none", "reasons" => []}}} =
             c |> register(parts(c, sent: nil, named: nil)) |> json_response(201)

    assert {:ok, deployment} = deploy_build(c, id)
    assert EiExport.export_state(Repo.get!(Deployment, deployment.id)) == :none
  end

  test "a document that is not the one the index names, or that it does not name, is refused",
       c do
    assert %{
             "reasons" => ["ei_export: is not the one bundle.json names, by its size and SHA-256"]
           } = c |> register(parts(c, sent: c.export <> " ")) |> json_response(422)

    assert %{"reasons" => ["ei_export: bundle.json names ei_export.json, and none was sent"]} =
             c |> register(parts(c, sent: nil)) |> json_response(422)

    assert %{"reasons" => ["ei_export: was sent, and bundle.json names no export document"]} =
             c |> register(parts(c, named: nil)) |> json_response(422)

    refute Repo.exists?(Build)
  end

  test "it follows the assistant document, and comes before a utility service's OpenAPI file",
       c do
    assistant = Ehos.AssistantFixtures.bytes([{"#{c.name}.flag_entry", "command"}])

    assert %{"message" => "A build's body ends with its part ei_export."} =
             c
             |> register(parts(c, trailing: [{"assistant", assistant}]))
             |> json_response(422)

    openapi_first =
      parts(c, sent: nil) ++ [{"openapi", "openapi: 3.1.0"}, {"ei_export", c.export}]

    assert %{"message" => "A build's body ends with its part openapi."} =
             c |> register(openapi_first) |> json_response(422)
  end

  test "a document past 1 MiB is refused before it is read", c do
    large = String.duplicate(" ", 1_048_577)
    conn = register(c, parts(c, sent: large, named: large))
    assert json_response(conn, 413)["error"] == "too_large"
  end

  test "a utility service's build carries none: the part refuses the build", c do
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

    assert %{"reasons" => ["export document: a utility service carries none"]} =
             c |> register(parts(c, manifest: service), name) |> json_response(422)

    refute Repo.exists?(Build)
  end
end
