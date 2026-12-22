defmodule Ehos.EiExport.KeepingTest do
  # D-EI: a deployment keeps the export document it brings, once per application and digest; one
  # EHOS refuses does not refuse the deployment, which keeps the reasons; a utility service carries
  # none; and what nothing names is removed. A promotion's is in `Ehos.PromotionsTest`, a
  # rotation's in `Ehos.DeploymentSecretsTest`, how one document is read
  # `Ehos.EiExport.DocumentTest`'s.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.EiExportFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment}
  alias Ehos.EiExport
  alias Ehos.EiExport.ExportDocument

  @moduletag evidence: "D-EI"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    %{admin: Scope.for_person(administrator), target: target}
  end

  defp deploy(c, opts),
    do: Deployments.deploy(c.admin, c.target, @image, File.read!(@v2), opts)

  defp deploy_events(outcome),
    do:
      Repo.all(from e in Event, where: e.action == "deployment.deploy" and e.outcome == ^outcome)

  test "keeps a document once for its application, by its digest, however often deployed", c do
    assert {:ok, first} = deploy(c, ei_export: export_bytes())
    assert {:ok, second} = deploy(c, ei_export: export_bytes())

    assert [%ExportDocument{} = kept] = Repo.all(ExportDocument)
    assert kept.document == export_document()
    assert kept.application_id == first.application_id
    assert Repo.reload!(first).ei_export_document_id == kept.id
    assert Repo.reload!(second).ei_export_document_id == kept.id
    assert EiExport.export_state(second) == {:exported, kept.id}
  end

  test "exports nothing from a deployment that brings no document", c do
    assert {:ok, deployment} = deploy(c, [])

    assert {deployment.ei_export_document_id, deployment.ei_export_refusal} == {nil, nil}
    assert EiExport.export_state(deployment) == :none
  end

  test "deploys with a document it refuses, keeps the reasons, recorded, and pauses the export",
       c do
    refused = export_document(%{"application" => "orders"})

    assert {:ok, deployment} = deploy(c, ei_export: export_bytes(refused))

    reasons = [
      "export document: /application: is orders, and the manifest deploys ledger; a document " <>
        "describes the application it comes with"
    ]

    assert Repo.reload!(deployment).ei_export_refusal == reasons
    assert deployment.ei_export_document_id == nil
    assert EiExport.export_state(deployment) == {:paused, reasons}
    refute Repo.exists?(ExportDocument)

    assert [%Event{details: %{"ei_export_refusal" => ^reasons}}] = deploy_events(:allowed)
  end

  test "never falls back to an earlier deployment's document", c do
    assert {:ok, _exported} = deploy(c, ei_export: export_bytes())
    assert {:ok, paused} = deploy(c, ei_export: "{")

    assert {:paused, ["export document: the export document is not JSON: " <> _]} =
             EiExport.export_state(paused)
  end

  test "refuses a utility service's document, recorded, and deploys nothing", c do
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

    assert Deployments.deploy(c.admin, c.target, @image, service, ei_export: export_bytes()) ==
             {:error, ["export document: a utility service carries none"]}

    assert [%Event{details: %{"refusals" => ["export document: a utility service carries none"]}}] =
             deploy_events(:refused)

    refute Repo.exists?(Deployment)
  end

  test "removes a document no deployment and no build names, and keeps one that is named", c do
    assert {:ok, deployment} = deploy(c, ei_export: export_bytes())
    kept = deployment.ei_export_document_id
    {:ok, read} = EiExport.read(export_bytes(), "ledger")
    other = EiExport.keep(deployment.application_id, %{read | digest: "sha256:other"})

    assert EiExport.remove_unkept(deployment.application_id, [kept, other]) == 1
    assert EiExport.documents([kept, other]) == %{kept => export_document()}
    assert EiExport.document(other) == nil
  end
end
