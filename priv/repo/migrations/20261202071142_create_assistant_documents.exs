defmodule Ehos.Repo.Migrations.CreateAssistantDocuments do
  use Ecto.Migration

  # D-214: each assistant document a deployment or a build brought, kept once per application by
  # the digest of its canonical form, never changed, and named by each deployment and build that
  # carried it. One a build brought is removed with the build once nothing names it
  # (Ehos.Builds.Expirer); what names it restricts its removal.
  @role "ehos_app"

  def up do
    create table(:assistant_documents, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :digest, :text, null: false
      add :document, :map, null: false
      add :inserted_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    # Two deployments bringing one document together keep it once.
    create unique_index(:assistant_documents, [:application_id, :digest])

    alter table(:deployments) do
      add :assistant_document_id,
          references(:assistant_documents, type: :binary_id, on_delete: :restrict)
    end

    alter table(:application_builds) do
      add :assistant_document_id,
          references(:assistant_documents, type: :binary_id, on_delete: :restrict)
    end

    # Read when a build's expiry asks whether anything still names a document.
    create index(:deployments, [:assistant_document_id],
             where: "assistant_document_id IS NOT NULL"
           )

    create index(:application_builds, [:assistant_document_id],
             where: "assistant_document_id IS NOT NULL"
           )

    # A document is written once, and removed whole when nothing names it.
    execute("REVOKE UPDATE, TRUNCATE ON assistant_documents FROM #{@role}")
  end

  def down do
    alter table(:application_builds) do
      remove :assistant_document_id
    end

    alter table(:deployments) do
      remove :assistant_document_id
    end

    drop table(:assistant_documents)
  end
end
