defmodule Ehos.Repo.Migrations.CreateDomainFeed do
  use Ecto.Migration

  # D-EI: the domain feed. Each activation of a deployment in a production environment, numbered
  # in the order the activations commit; what the renderer made of it; the item it wrote and the
  # item's parts. Each is written once and never changed or removed. The attempts at an
  # activation are counted apart, and change.
  #
  # The three tables in use that the activations name are locked first, in the order in which a
  # transaction writes them: a deployment makes its application before itself, and an environment's
  # removal withdraws the deployments there before it marks the environment. So one of the two waits
  # for the other, and neither deadlocks.
  @role "ehos_app"

  def up do
    execute("SET LOCAL lock_timeout = '5s'")
    execute("LOCK TABLE applications, deployments, environments IN SHARE ROW EXCLUSIVE MODE")

    create table(:domain_activations, primary_key: [type: :identity]) do
      add :deployment_id, references(:deployments, type: :binary_id, on_delete: :restrict),
        null: false

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict),
        null: false

      add :image, :text, null: false
      # Null for one the backfill made: EHOS does not know when it became active.
      add :activated_at, :utc_datetime_usec
      add :backfilled, :boolean, null: false, default: false
      add :graph, :boolean, null: false
      add :inserted_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    create unique_index(:domain_activations, [:deployment_id])
    create index(:domain_activations, [:application_id, :environment_id, :id])

    create table(:domain_feed_outcomes, primary_key: false) do
      add :activation_id,
          references(:domain_activations, type: :bigint, on_delete: :restrict),
          primary_key: true

      add :outcome, :text, null: false
      add :reason, :text
      add :inserted_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    create constraint(:domain_feed_outcomes, :known_outcome,
             check: "outcome IN ('item', 'no_change', 'no_documents', 'failed')"
           )

    create table(:domain_feed_items, primary_key: false) do
      add :activation_id,
          references(:domain_feed_outcomes,
            column: :activation_id,
            type: :bigint,
            on_delete: :restrict
          ),
          primary_key: true

      add :kind, :text, null: false
      add :from_version, :text
      add :to_version, :text, null: false
      add :since, :text
      add :renderer, :text, null: false
      add :published_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    create constraint(:domain_feed_items, :known_kind, check: "kind IN ('full', 'change')")

    create table(:domain_feed_parts, primary_key: false) do
      add :activation_id,
          references(:domain_feed_items,
            column: :activation_id,
            type: :bigint,
            on_delete: :restrict
          ),
          primary_key: true

      add :position, :integer, primary_key: true
      add :part, :text, null: false
      add :scope, :text, null: false
      add :key, :text, null: false
      add :heading, :text, null: false
      add :index, :integer, null: false
      add :count, :integer, null: false
      add :markdown, :text, null: false
      add :rules, :integer, null: false
      add :bytes, :integer, null: false
      add :over_budget, :boolean, null: false
    end

    create table(:domain_feed_attempts, primary_key: false) do
      add :activation_id,
          references(:domain_activations, type: :bigint, on_delete: :restrict),
          primary_key: true

      add :failures, :integer, null: false
      add :reason, :text, null: false
      add :updated_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    for table <- ~w(domain_activations domain_feed_outcomes domain_feed_items domain_feed_parts) do
      execute("REVOKE UPDATE, DELETE, TRUNCATE ON #{table} FROM #{@role}")
    end
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")
    execute("LOCK TABLE applications, deployments, environments IN ACCESS EXCLUSIVE MODE")
    drop table(:domain_feed_attempts)
    drop table(:domain_feed_parts)
    drop table(:domain_feed_items)
    drop table(:domain_feed_outcomes)
    drop table(:domain_activations)
  end
end
