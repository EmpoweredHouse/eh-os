defmodule Ehos.Repo.Migrations.AddKindToGraphDocuments do
  use Ecto.Migration

  # D-134, #884: a deployment also carries its contracts' and process modules' graph documents,
  # each kept as a domain's is and named by its id. Every document kept before is a domain's.
  def change do
    alter table(:graph_documents) do
      add :kind, :text, null: false, default: "domain"
      add :name, :text
    end

    create constraint(:graph_documents, :graph_documents_kind_named,
             check:
               "(kind = 'domain' AND name IS NULL) OR " <>
                 "(kind IN ('contract', 'process') AND name IS NOT NULL)"
           )
  end
end
