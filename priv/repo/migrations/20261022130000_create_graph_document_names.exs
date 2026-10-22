defmodule Ehos.Repo.Migrations.CreateGraphDocumentNames do
  use Ecto.Migration

  # D-132, #725: the names each kept graph document publishes under and subscribes to, taken out of
  # it once, when it is kept, so that the check at a promotion reads them without decoding any
  # document. Written with the document, never changed; a document kept before this migration gets
  # its names here, read as `Ehos.Landscape.Names` reads them.
  @role "ehos_app"

  def up do
    create table(:graph_document_names, primary_key: false) do
      add :graph_document_id,
          references(:graph_documents, type: :binary_id, on_delete: :restrict),
          null: false,
          primary_key: true

      add :publishes, :boolean, null: false, primary_key: true
      add :name, :text, null: false, primary_key: true
    end

    execute("""
    INSERT INTO graph_document_names (graph_document_id, publishes, name)
    SELECT DISTINCT g.id, r.publishes, p->>'name'
    FROM graph_documents g
    CROSS JOIN LATERAL (
      SELECT true AS publishes, rel->>'to' AS publication
      FROM jsonb_array_elements(coalesce(g.document #> '{relations,publishes}', '[]')) rel
      UNION ALL
      SELECT false, rel->>'from'
      FROM jsonb_array_elements(coalesce(g.document #> '{relations,subscribed_by}', '[]')) rel
    ) r
    JOIN LATERAL jsonb_array_elements(coalesce(g.document #> '{nodes,publication}', '[]')) p
      ON p->>'id' = r.publication
    WHERE jsonb_typeof(p->'name') = 'string' AND p->>'name' <> ''
    """)

    # A document kept from now on by an instance of EHOS from before this migration, while an
    # upgrade rolls, gets no names: it says so, and the check reads its names from it.
    alter table(:graph_documents) do
      add :names_kept, :boolean, null: false, default: true
    end

    execute("ALTER TABLE graph_documents ALTER COLUMN names_kept SET DEFAULT false")

    execute("REVOKE UPDATE, DELETE, TRUNCATE ON graph_document_names FROM #{@role}")
  end

  def down do
    alter table(:graph_documents) do
      remove :names_kept
    end

    drop table(:graph_document_names)
  end
end
