defmodule Ehos.Repo.Migrations.CreateApplicationsAndScopeRoleBindings do
  use Ecto.Migration

  def change do
    # D-32: an application exists from its first manifest on, and its name is its namespace.
    create table(:applications, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string, null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:applications, [:name])

    # D-38: a version is the canonical form of a manifest, keyed by its digest. Kept forever.
    create table(:manifest_versions, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :digest, :string, null: false
      add :canonical, :text, null: false

      add :submitted_by_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      # Microseconds, so the order of versions is the order they arrived in.
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:manifest_versions, [:application_id, :digest])

    # D-32: in force per environment. One row per application and environment, moved by each
    # activation; the audit record (step 5) keeps the history.
    create table(:versions_in_force, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict),
        null: false

      add :manifest_version_id,
          references(:manifest_versions, type: :binary_id, on_delete: :restrict),
          null: false

      add :activated_by_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      add :activated_at, :utc_datetime, null: false
    end

    create unique_index(:versions_in_force, [:application_id, :environment_id])

    # D-31: a binding's scope is the whole platform (both empty), one application, or one
    # application in one environment.
    alter table(:role_bindings) do
      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict)
      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict)
    end

    create constraint(:role_bindings, :environment_needs_application,
             check: "environment_id IS NULL OR application_id IS NOT NULL"
           )

    # P-6: an application's role is only ever bound in one application and one environment.
    create constraint(:role_bindings, :application_role_in_one_environment,
             check: "role LIKE 'ehos.%' OR environment_id IS NOT NULL"
           )

    drop unique_index(:role_bindings, [:principal_id, :role])

    create unique_index(:role_bindings, [:principal_id, :role, :application_id, :environment_id],
             nulls_distinct: false
           )
  end
end
