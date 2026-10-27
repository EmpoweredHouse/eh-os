defmodule Ehos.Repo.Migrations.LetUnusedGraphDocumentsBeRemoved do
  use Ecto.Migration

  # D-146, #1032: a graph document a build brought is removed with the build once no deployment and
  # no other build keeps it (Ehos.Builds.Expirer), so the runtime role may delete a document and its
  # names, never change them. What a deployment carried stays written once and never removed.
  @role "ehos_app"

  def up do
    execute("GRANT DELETE ON graph_documents TO #{@role}")
    execute("GRANT DELETE ON graph_document_names TO #{@role}")
  end

  def down do
    execute("REVOKE DELETE ON graph_document_names FROM #{@role}")
    execute("REVOKE DELETE ON graph_documents FROM #{@role}")
  end
end
