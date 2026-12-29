defmodule EhosWeb.EiExportControllerTest do
  # D-EI: what each application in force in production lets out to recipients, through EHOS's API,
  # to whoever manages the recipients alone.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Audit.Event
  alias Ehos.Deployments.Deployment
  alias Ehos.EiExport
  alias Ehos.EiExportFixtures
  alias Ehos.Repo

  @moduletag evidence: "D-EI"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    production = environment_fixture(%{name: "live-#{unique()}", type: "production"})
    %{administrator: administrator, production: production}
  end

  test "gives each application in production with its views, and what does not leave", c do
    exporting = submitted(c, "books")
    paused = submitted(c, "wages")
    document = EiExportFixtures.export_document(%{"application" => exporting.name})

    {:ok, kept} = document |> EiExportFixtures.export_bytes() |> EiExport.read(exporting.name)
    id = EiExport.keep(exporting.version.application_id, kept)
    in_books = deployed(c, exporting, c.production, ei_export_document_id: id)
    in_wages = deployed(c, paused, c.production, ei_export_refusal: ["export document: refused"])
    in_wards = deployed(c, submitted(c, "wards"), c.production, [])
    _elsewhere = deployed(c, submitted(c, "other"), environment_fixture(), [])

    assert %{"exports" => [books, wages, wards]} =
             c.conn |> as(c.administrator) |> get(~p"/api/v1/ei-exports") |> json_response(200)

    assert books == %{
             "environment" => c.production.name,
             "application" => exporting.name,
             "deployment" => in_books.id,
             "version" => "sha256:abababababab",
             "state" => "exported",
             "reasons" => [],
             "views" => [
               %{
                 "name" => "entries",
                 "label" => "Entries",
                 "document" => false,
                 "fields" => ["entry_id", "member_id", "account_id", "lines"]
               },
               %{
                 "name" => "accounts",
                 "label" => "Accounts",
                 "document" => true,
                 "fields" => ["account_id", "name"]
               }
             ],
             "notExported" => [%{"name" => "audit_log", "reason" => "refused"}]
           }

    assert wages == %{
             "environment" => c.production.name,
             "application" => paused.name,
             "deployment" => in_wages.id,
             "version" => "sha256:abababababab",
             "state" => "paused",
             "reasons" => ["export document: refused"],
             "views" => [],
             "notExported" => []
           }

    # An application whose contracts mark no read model is here, so an administrator sees that
    # nothing of it leaves; the role's catalog does not name it.
    assert %{"state" => "none", "reasons" => [], "views" => [], "notExported" => []} = wards
    assert wards["deployment"] == in_wards.id
  end

  test "is refused, and recorded, to a person who does not manage recipients", c do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    assert %{"error" => "forbidden"} =
             c.conn |> as(operator) |> get(~p"/api/v1/ei-exports") |> json_response(403)

    assert %Event{outcome: :refused, reason: "missing_capability"} =
             Repo.get_by!(Event, action: "ei_export.read", actor_id: operator.id)
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end

  defp unique, do: System.unique_integer([:positive])

  defp submitted(c, name) do
    name = "#{name}#{unique()}"
    version = submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), name))
    %{name: name, version: version}
  end

  defp deployed(c, application, environment, export) do
    digest = "sha256:" <> String.duplicate("ab", 32)

    Repo.insert!(%Deployment{
      ei_export_document_id: export[:ei_export_document_id],
      ei_export_refusal: export[:ei_export_refusal],
      application_id: application.version.application_id,
      environment_id: environment.id,
      manifest_version_id: application.version.id,
      image: "registry.example/#{application.name}@" <> digest,
      image_digest: digest,
      manifest_digest: application.version.digest,
      authority_digest: "sha256:" <> String.duplicate("0", 64),
      names: [],
      object: "#{application.name}-#{environment.name}",
      state: :active,
      deployed_by_id: c.administrator.id
    })
  end
end
