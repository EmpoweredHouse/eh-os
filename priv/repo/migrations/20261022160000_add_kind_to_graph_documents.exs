defmodule Ehos.Repo.Migrations.AddKindToGraphDocuments do
  use Ecto.Migration

  # D-134, #884: a deployment also carries its contracts' and process modules' graph documents,
  # each kept as a domain's is and named by its id. Every document kept before is a domain's. What
  # a deployment carried of them is kept apart from its domains', so that an EHOS from before this
  # migration, while an upgrade rolls or after a rollback, joins only domains into a landscape.
  @role "ehos_app"

  def up do
    alter table(:graph_documents) do
      add :kind, :text, null: false, default: "domain"
      add :name, :text
    end

    create constraint(:graph_documents, :graph_documents_kind_named,
             check:
               "(kind = 'domain' AND name IS NULL) OR " <>
                 "(kind IN ('contract', 'process') AND name IS NOT NULL)"
           )

    create table(:deployment_graph_parts, primary_key: false) do
      add :deployment_id,
          references(:deployments, type: :binary_id, on_delete: :restrict),
          null: false,
          primary_key: true

      add :graph_document_id,
          references(:graph_documents, type: :binary_id, on_delete: :restrict),
          null: false,
          primary_key: true
    end

    create index(:deployment_graph_parts, [:graph_document_id])

    execute("REVOKE UPDATE, DELETE, TRUNCATE ON deployment_graph_parts FROM #{@role}")
  end

  def down do
    drop table(:deployment_graph_parts)

    # What is left would be taken for a domain's once this runs up again.
    execute("DELETE FROM graph_documents WHERE kind <> 'domain'")
    drop constraint(:graph_documents, :graph_documents_kind_named)

    alter table(:graph_documents) do
      remove :name
      remove :kind
    end
  end
end
