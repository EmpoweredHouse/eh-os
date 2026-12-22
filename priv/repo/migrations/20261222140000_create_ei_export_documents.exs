defmodule Ehos.Repo.Migrations.CreateEiExportDocuments do
  use Ecto.Migration

  # D-EI: each export document a deployment or a build brought, kept once per application by the
  # digest of its canonical form, never changed, and named by each deployment and build that
  # carried it, as an assistant document is. A document EHOS refused is not kept: its reasons are,
  # on the deployment or the build, and its export is paused.
  @role "ehos_app"

  def up do
    create table(:ei_export_documents, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :digest, :text, null: false
      add :document, :map, null: false
      add :inserted_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    # Two deployments bringing one document together keep it once.
    create unique_index(:ei_export_documents, [:application_id, :digest])

    for table <- [:deployments, :application_builds] do
      alter table(table) do
        add :ei_export_document_id,
            references(:ei_export_documents, type: :binary_id, on_delete: :restrict)

        add :ei_export_refusal, {:array, :text}
      end

      # Read when a build's expiry asks whether anything still names a document.
      create index(table, [:ei_export_document_id], where: "ei_export_document_id IS NOT NULL")
    end

    # A document is written once, and removed whole when nothing names it.
    execute("REVOKE UPDATE, TRUNCATE ON ei_export_documents FROM #{@role}")
  end

  def down do
    for table <- [:application_builds, :deployments] do
      alter table(table) do
        remove :ei_export_refusal
        remove :ei_export_document_id
      end
    end

    drop table(:ei_export_documents)
  end
end
