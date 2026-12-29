defmodule Ehos.Repo.Migrations.AddEiExportToApplicationBuilds do
  use Ecto.Migration

  # D-EI: a build keeps the export document its bundle named, as a deployment does, and a deployment
  # of the build carries it. A document EHOS refused is not kept: its reasons are, on the build, and
  # a deployment of the build pauses its export with them. The builds are in use while this runs: it
  # gives up after 5 seconds rather than make each request wait.
  def up do
    execute("SET LOCAL lock_timeout = '5s'")

    alter table(:application_builds) do
      add :ei_export_document_id,
          references(:ei_export_documents, type: :binary_id, on_delete: :restrict)

      add :ei_export_refusal, {:array, :text}
    end

    # Read when a build's expiry asks whether anything still names a document, and by the checks of
    # the foreign keys when it removes one, as 20261229192939's index of the deployments is.
    create index(:application_builds, [:ei_export_document_id],
             where: "ei_export_document_id IS NOT NULL"
           )
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    alter table(:application_builds) do
      remove :ei_export_document_id
      remove :ei_export_refusal
    end
  end
end
