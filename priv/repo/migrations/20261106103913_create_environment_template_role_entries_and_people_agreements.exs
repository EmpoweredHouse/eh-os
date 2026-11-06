defmodule Ehos.Repo.Migrations.CreateEnvironmentTemplateRoleEntriesAndPeopleAgreements do
  use Ecto.Migration

  # D-161: what an environment template holds, per application, about who may use an ephemeral
  # environment made from it, and whether an environment takes it.
  def change do
    create table(:environment_template_role_entries, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :template_id,
          references(:environment_templates, type: :binary_id, on_delete: :restrict),
          null: false

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :person_id, references(:principals, type: :binary_id, on_delete: :restrict), null: false

      add :role, :string, null: false

      # Rule 4: the setter's authority is checked again when the entry is used.
      add :set_by_id, references(:principals, type: :binary_id, on_delete: :restrict), null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(
             :environment_template_role_entries,
             [:template_id, :application_id, :person_id, :role],
             name: :environment_template_role_entries_once
           )

    create index(:environment_template_role_entries, [:application_id])
    create index(:environment_template_role_entries, [:person_id])
    create index(:environment_template_role_entries, [:set_by_id])

    create table(:environment_template_people_agreements, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :template_id,
          references(:environment_templates, type: :binary_id, on_delete: :restrict),
          null: false

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :agreed_by_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:environment_template_people_agreements, [:template_id, :application_id])
    create index(:environment_template_people_agreements, [:application_id])
    create index(:environment_template_people_agreements, [:agreed_by_id])

    # Rule 8: whether an environment takes its template's role entries and people agreement, chosen
    # when it is made. Production has no template and takes nothing from one.
    alter table(:environments) do
      add :template_entries, :boolean, null: false, default: true
    end
  end
end
