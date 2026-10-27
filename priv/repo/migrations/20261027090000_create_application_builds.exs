defmodule Ehos.Repo.Migrations.CreateApplicationBuilds do
  use Ecto.Migration

  # D-146, #1032: a build an application's pipeline, or a person, registered: the image by its
  # digest, the bundle (the manifest's bytes, bundle.json's digest, the graph documents kept once
  # per application and linked here), the fields GitHub's token named when a pipeline registered
  # it, the fields the run or the person stated, and who registered it, when. A build is never
  # changed: it is removed whole when no deployment names it (Ehos.Builds.Expirer).
  @role "ehos_app"

  def up do
    create table(:application_builds, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :image, :text, null: false
      add :image_digest, :text, null: false
      add :manifest, :binary, null: false
      add :manifest_digest, :text, null: false
      add :bundle_digest, :text, null: false
      add :graph_skipped_versions, {:array, :integer}, null: false, default: []

      # From GitHub's token, by the exchange that issued the credential; none for a person's.
      add :repository_id, :bigint
      add :repository, :text
      add :ref, :text
      add :commit, :text
      add :event, :text
      add :workflow, :text
      add :run_id, :bigint
      add :run_attempt, :integer

      # What the run or the person stated, each field in its form (Ehos.Builds.Stated).
      add :stated, :map, null: false, default: %{}

      add :registered_by_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      add :registered_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    # One build per run attempt, by repository: the same attempt registering again gets it.
    create unique_index(
             :application_builds,
             [:application_id, :repository_id, :run_id, :run_attempt],
             where: "run_id IS NOT NULL",
             name: :application_builds_one_per_run_attempt
           )

    # Listed by ref, newest first, and removed by ref and age (Ehos.Builds.Expirer).
    create index(:application_builds, [:application_id, :ref, :registered_at])
    create index(:application_builds, [:application_id, :registered_at, :id])
    create index(:application_builds, [:registered_at])

    # A token's fields come together, or not at all.
    create constraint(:application_builds, :token_fields_together,
             check:
               "(run_id IS NULL AND repository_id IS NULL AND run_attempt IS NULL) OR " <>
                 "(run_id IS NOT NULL AND repository_id IS NOT NULL AND run_attempt IS NOT NULL)"
           )

    create table(:build_graph_documents, primary_key: false) do
      add :build_id, references(:application_builds, type: :binary_id, on_delete: :restrict),
        null: false,
        primary_key: true

      add :graph_document_id,
          references(:graph_documents, type: :binary_id, on_delete: :restrict),
          null: false,
          primary_key: true
    end

    create index(:build_graph_documents, [:graph_document_id])

    # Written once; a build and its links are removed whole, never changed.
    execute("REVOKE UPDATE, TRUNCATE ON application_builds FROM #{@role}")
    execute("REVOKE UPDATE, TRUNCATE ON build_graph_documents FROM #{@role}")
  end

  def down do
    drop table(:build_graph_documents)
    drop table(:application_builds)
  end
end
