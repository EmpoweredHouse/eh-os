defmodule Ehos.Repo.Migrations.CreateEiExportDocuments do
  use Ecto.Migration

  # D-EI: each export document a deployment brought, kept once per application by the digest of its
  # canonical form, never changed, and named by each deployment that carried it. A build carries
  # one from a later migration. The deployment's columns are 20261229192939's, which locks `deployments` alone.
  @role "ehos_app"

  def up do
    execute("SET LOCAL lock_timeout = '5s'")

    create table(:ei_export_documents, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :digest, :text, null: false
      add :document, :map, null: false
      # Counted when the document is kept, so that the role's catalog reads no document.
      add :exported_views, :integer, null: false
      add :inserted_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    # Two deployments bringing one document together keep it once.
    create unique_index(:ei_export_documents, [:application_id, :digest])

    # A document is written once, and never changed.
    execute("REVOKE UPDATE, TRUNCATE ON ei_export_documents FROM #{@role}")

    # D-266: a document says what may leave, so one added by hand under the digest of the next one
    # would let out what the application's team did not. Its application and digest are kept.
    execute("""
    CREATE TRIGGER trace_change_of_rights
    AFTER INSERT OR UPDATE OR DELETE ON public.ei_export_documents
    FOR EACH ROW EXECUTE FUNCTION public.trace_change_of_rights('', '', 'application_id digest')
    """)
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    # A database that ran this migration while builds carried a document has their columns too.
    alter table(:application_builds) do
      remove_if_exists :ei_export_refusal
      remove_if_exists :ei_export_document_id
    end

    drop table(:ei_export_documents)
  end
end
