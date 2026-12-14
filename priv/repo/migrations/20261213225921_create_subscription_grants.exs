defmodule Ehos.Repo.Migrations.CreateSubscriptionGrants do
  use Ecto.Migration

  # D-226: since when each grant of a subscription is in force, per application, environment, event
  # and engine consumer, with the version in force that last carried it. A row goes with its
  # version in force: a removal of the application there, of the environment, or of a preview's
  # copy drops it.
  def change do
    create table(:subscription_grants, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :version_in_force_id,
          references(:versions_in_force, type: :binary_id, on_delete: :delete_all),
          null: false

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict),
        null: false

      add :event, :text, null: false
      add :engine_consumer, :text, null: false
      add :since, :utc_datetime_usec, null: false

      add :manifest_version_id,
          references(:manifest_versions, type: :binary_id, on_delete: :restrict),
          null: false
    end

    create unique_index(:subscription_grants, [
             :application_id,
             :environment_id,
             :event,
             :engine_consumer
           ])

    # The checks of the foreign keys find a row by these.
    create index(:subscription_grants, [:version_in_force_id])
    create index(:subscription_grants, [:environment_id])
    create index(:subscription_grants, [:manifest_version_id])
  end
end
