defmodule Ehos.Repo.Migrations.AddModuleToGraphDocuments do
  use Ecto.Migration

  # D-134, #890: the module of the domain a graph document is of, which the page of a deployment's
  # domain looks documents up by, kept beside it so that finding one does not read every document a
  # deployment carried whole. Every document names it (`domain` in graph.v1). Generated from the
  # document, so that a row an EHOS from before this migration writes, while an upgrade rolls or
  # after a rollback, has it too.
  def up do
    execute("""
    ALTER TABLE graph_documents
      ADD COLUMN module text GENERATED ALWAYS AS (document->>'domain') STORED
    """)
  end

  def down do
    alter table(:graph_documents) do
      remove :module
    end
  end
end
