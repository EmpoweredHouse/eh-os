defmodule Ehos.Repo.Migrations.AddEiExportToDeployments do
  use Ecto.Migration

  # D-EI: a deployment names the export document it brought. One EHOS refused is not kept: its
  # reasons are, here, and the deployment's export is paused.
  #
  # Alone in its transaction, so it holds the lock of no other table in use. A database that ran
  # 20261229083128 while it added the columns has them.
  def up do
    execute("SET LOCAL lock_timeout = '5s'")

    # In SQL, because Ecto adds the foreign key apart, also when the column is there.
    execute("""
    ALTER TABLE deployments
      ADD COLUMN IF NOT EXISTS ei_export_document_id uuid
        CONSTRAINT deployments_ei_export_document_id_fkey
        REFERENCES ei_export_documents (id) ON DELETE RESTRICT,
      ADD COLUMN IF NOT EXISTS ei_export_refusal text[]
    """)

    # For the check of the foreign key when a document is removed.
    create_if_not_exists index(:deployments, [:ei_export_document_id],
                           where: "ei_export_document_id IS NOT NULL"
                         )
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    alter table(:deployments) do
      remove :ei_export_refusal
      remove :ei_export_document_id
    end
  end
end
