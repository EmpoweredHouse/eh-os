defmodule Ehos.Repo.Migrations.AddEiExportToApplicationBuilds do
  use Ecto.Migration

  # D-EI: a build keeps the export document its bundle named, as a deployment does, and a deployment
  # of the build carries it. A document EHOS refused is not kept: its reasons are, on the build, and
  # a deployment of the build pauses its export with them.
  def change do
    alter table(:application_builds) do
      add :ei_export_document_id,
          references(:ei_export_documents, type: :binary_id, on_delete: :restrict)

      add :ei_export_refusal, {:array, :text}
    end

    # Read when a build's expiry asks whether anything still names a document, and by the checks of
    # the foreign keys when it removes one.
    create index(:deployments, [:ei_export_document_id],
             where: "ei_export_document_id IS NOT NULL"
           )

    create index(:application_builds, [:ei_export_document_id],
             where: "ei_export_document_id IS NOT NULL"
           )
  end
end
