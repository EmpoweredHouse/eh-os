defmodule Ehos.Repo.Migrations.CreateResourcesAndResourceBindings do
  use Ecto.Migration

  # D-54: the register of resources, and the bindings that say which resource satisfies a need in
  # an environment, by default or for one application there.
  def change do
    create table(:resources, primary_key: false) do
      add :id, :binary_id, primary_key: true
      # The CloudNativePG Cluster's name in ehos-data, from the chart's list.
      add :name, :string, null: false
      add :kind, :string, null: false
      add :provider, :string, null: false
      # The PostgreSQL major version it runs.
      add :version, :integer, null: false
      # D-57: `production` or `non_production`, set once, after registration, by a person.
      add :serves, :string
      add :serves_set_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:resources, [:name])

    create constraint(:resources, :serves_is_a_class,
             check: "serves IS NULL OR serves IN ('production', 'non_production')"
           )

    create constraint(:resources, :serves_set_with_its_time,
             check: "(serves IS NULL) = (serves_set_at IS NULL)"
           )

    create table(:resource_bindings, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict),
        null: false

      add :kind, :string, null: false

      add :resource_id, references(:resources, type: :binary_id, on_delete: :restrict),
        null: false

      # Null for the environment's default; an application's own binding overrides it there.
      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict)
      # The schema, `<application>_<environment>`, derived once and kept (D-54); an application's
      # binding only.
      add :schema, :string
      # When a deployment first used the binding, after which it does not move (D-54).
      add :used_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:resource_bindings, [:environment_id, :kind],
             where: "application_id IS NULL",
             name: :resource_bindings_default_index
           )

    create unique_index(:resource_bindings, [:environment_id, :kind, :application_id],
             where: "application_id IS NOT NULL",
             name: :resource_bindings_application_index
           )

    # Two bindings never share a schema's name, on any resource (D-54).
    create unique_index(:resource_bindings, [:schema], where: "schema IS NOT NULL")
    # An environment's bindings, and whether any names it (D-58): the unique indexes are partial.
    create index(:resource_bindings, [:environment_id])
    create index(:resource_bindings, [:resource_id])
    create index(:resource_bindings, [:application_id])

    create constraint(:resource_bindings, :schema_is_an_applications,
             check: "(application_id IS NULL) = (schema IS NULL)"
           )

    # 57 leaves room for `_owner` within PostgreSQL's 63 (D-54).
    create constraint(:resource_bindings, :schema_fits_its_roles,
             check: "schema IS NULL OR length(schema) <= 57"
           )
  end
end
