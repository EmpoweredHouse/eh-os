defmodule Ehos.Repo.Migrations.LetUnusedGraphDocumentsBeRemoved do
  use Ecto.Migration

  # D-146, #1032: a graph document a build brought is removed with the build once no deployment and
  # no other build keeps it (Ehos.Builds.Expirer). The runtime role may delete a document, never
  # change it; what a deployment carried keeps it, by its foreign keys, which restrict. A
  # document's names go with it, by their own foreign key, and the runtime role may not delete them
  # otherwise: the check at a promotion (D-132) reads them, so they stay append-only to it.
  @role "ehos_app"

  def up do
    execute("GRANT DELETE ON graph_documents TO #{@role}")

    execute("""
    ALTER TABLE graph_document_names
      DROP CONSTRAINT graph_document_names_graph_document_id_fkey,
      ADD CONSTRAINT graph_document_names_graph_document_id_fkey
        FOREIGN KEY (graph_document_id) REFERENCES graph_documents (id) ON DELETE CASCADE
    """)
  end

  def down do
    execute("""
    ALTER TABLE graph_document_names
      DROP CONSTRAINT graph_document_names_graph_document_id_fkey,
      ADD CONSTRAINT graph_document_names_graph_document_id_fkey
        FOREIGN KEY (graph_document_id) REFERENCES graph_documents (id) ON DELETE RESTRICT
    """)

    execute("REVOKE DELETE ON graph_documents FROM #{@role}")
  end
end
