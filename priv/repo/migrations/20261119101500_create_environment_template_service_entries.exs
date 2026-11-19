defmodule Ehos.Repo.Migrations.CreateEnvironmentTemplateServiceEntries do
  use Ecto.Migration

  # D-188: the utility services an environment template names for an application, each copied into
  # its ephemeral environments from the version in force in a production environment, the source.
  def change do
    create table(:environment_template_service_entries, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :template_id,
          references(:environment_templates, type: :binary_id, on_delete: :restrict),
          null: false

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :service_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :source_id, references(:environments, type: :binary_id, on_delete: :restrict),
        null: false

      # Rule 2: each setter's authority is checked again when the entry is used.
      add :set_by_id, references(:principals, type: :binary_id, on_delete: :restrict), null: false
      # When the service's side last set it; the application's side leaves it.
      add :set_at, :utc_datetime_usec, null: false

      add :application_agreed_by_id,
          references(:principals, type: :binary_id, on_delete: :restrict)

      add :application_agreed_at, :utc_datetime_usec
      add :application_hosts, {:array, :string}, null: false, default: []

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(
             :environment_template_service_entries,
             [:template_id, :application_id, :service_id],
             name: :environment_template_service_entries_once
           )

    create index(:environment_template_service_entries, [:application_id])
    create index(:environment_template_service_entries, [:service_id])
    create index(:environment_template_service_entries, [:source_id])
    create index(:environment_template_service_entries, [:set_by_id])
    create index(:environment_template_service_entries, [:application_agreed_by_id])
  end
end
