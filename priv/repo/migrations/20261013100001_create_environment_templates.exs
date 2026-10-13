defmodule Ehos.Repo.Migrations.CreateEnvironmentTemplates do
  use Ecto.Migration

  # D-98: the templates an ephemeral environment is made from, the installation's, each with a
  # default resource for each kind of need and a seed profile; at most one is the default.
  def change do
    create table(:environment_templates, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string, null: false
      add :seed_profile, :string
      add :default, :boolean, null: false, default: false
      add :removed_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    # A removed template keeps its row, which environments made from it name, and frees its name.
    create unique_index(:environment_templates, [:name],
             where: "removed_at IS NULL",
             name: :environment_templates_name_index
           )

    create unique_index(:environment_templates, [:default],
             where: "\"default\" AND removed_at IS NULL",
             name: :environment_templates_default_index
           )

    create constraint(:environment_templates, :name_is_a_label,
             check: "name ~ '^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$'"
           )

    create constraint(:environment_templates, :seed_profile_is_a_word,
             check: "seed_profile IS NULL OR seed_profile ~ '^[a-z0-9_]{1,63}$'"
           )

    create constraint(:environment_templates, :removed_is_not_default,
             check: "removed_at IS NULL OR NOT \"default\""
           )

    create table(:environment_template_bindings, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :template_id,
          references(:environment_templates, type: :binary_id, on_delete: :delete_all),
          null: false

      add :kind, :string, null: false

      add :resource_id, references(:resources, type: :binary_id, on_delete: :restrict),
        null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:environment_template_bindings, [:template_id, :kind])
    create index(:environment_template_bindings, [:resource_id])
  end
end
