defmodule Ehos.Repo.Migrations.AddModuleToGraphDocuments do
  use Ecto.Migration

  # D-134, #890: the module of the domain a graph document is of, which the page of a deployment's
  # domain looks documents up by, kept beside it so that finding one does not read every document a
  # deployment carried whole. Every document names it (`domain` in graph.v1).
  def up do
    alter table(:graph_documents) do
      add :module, :text
    end

    execute("UPDATE graph_documents SET module = document->>'domain'")
  end

  def down do
    alter table(:graph_documents) do
      remove :module
    end
  end
end
