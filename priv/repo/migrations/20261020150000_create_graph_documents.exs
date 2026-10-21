defmodule Ehos.Repo.Migrations.CreateGraphDocuments do
  use Ecto.Migration

  # D-123, #774: each domain's graph document a deployment brought, kept once per application by
  # the digest EHOS computes over what it keeps, never changed; what each deployment carried; and
  # the versions of the format it skipped, of which EHOS keeps only the number.
  @role "ehos_app"

  def up do
    create table(:graph_documents, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :digest, :string, null: false
      add :domain, :text, null: false
      add :document, :map, null: false
      add :inserted_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    # Two deployments bringing one document together keep it once.
    create unique_index(:graph_documents, [:application_id, :digest])

    create table(:deployment_graph_documents, primary_key: false) do
      add :deployment_id,
          references(:deployments, type: :binary_id, on_delete: :restrict),
          null: false,
          primary_key: true

      add :graph_document_id,
          references(:graph_documents, type: :binary_id, on_delete: :restrict),
          null: false,
          primary_key: true
    end

    create index(:deployment_graph_documents, [:graph_document_id])

    alter table(:deployments) do
      add :graph_skipped_versions, {:array, :integer}, null: false, default: []
    end

    # A document and what a deployment carried are written once, and never changed or removed.
    execute("REVOKE UPDATE, DELETE, TRUNCATE ON graph_documents FROM #{@role}")
    execute("REVOKE UPDATE, DELETE, TRUNCATE ON deployment_graph_documents FROM #{@role}")
  end

  def down do
    alter table(:deployments) do
      remove :graph_skipped_versions
    end

    drop table(:deployment_graph_documents)
    drop table(:graph_documents)
  end
end
