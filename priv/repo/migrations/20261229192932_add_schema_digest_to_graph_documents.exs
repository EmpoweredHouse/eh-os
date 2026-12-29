defmodule Ehos.Repo.Migrations.AddSchemaDigestToGraphDocuments do
  use Ecto.Migration

  # D-EI: a graph document keeps the digest of the schema it was pruned with, so that a move of the
  # pin is not read as a change of the business. Null for one kept before this column.
  #
  # Alone in its transaction: an approval reads the documents and then writes the deployment, so
  # holding this table's lock and the deployments' at once could deadlock with one. A database that
  # ran 20261229083121 while it added the column has it.
  def up do
    execute("SET LOCAL lock_timeout = '5s'")

    alter table(:graph_documents) do
      add_if_not_exists :schema_digest, :text
    end
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    alter table(:graph_documents) do
      remove :schema_digest
    end
  end
end
