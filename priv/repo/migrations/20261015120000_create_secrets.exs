defmodule Ehos.Repo.Migrations.CreateSecrets do
  use Ecto.Migration

  # D-99, D-103: what EHOS keeps of a secret people supply, never its value, which is in OpenBao.
  # A secret is an application's, in one environment or as a template's default for it; its
  # versions are OpenBao's numbers, each with who set it and when.
  def change do
    create table(:secrets, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_id, references(:applications, type: :binary_id, on_delete: :restrict),
        null: false

      add :environment_id, references(:environments, type: :binary_id, on_delete: :restrict)

      add :template_id,
          references(:environment_templates, type: :binary_id, on_delete: :restrict)

      add :name, :string, null: false
      add :path, :string, null: false
      add :current_version, :integer, null: false

      timestamps(type: :utc_datetime)
    end

    create constraint(:secrets, :in_an_environment_or_a_template,
             check: "(environment_id IS NULL) <> (template_id IS NULL)"
           )

    create constraint(:secrets, :name_is_a_word, check: "name ~ '^[a-z][a-z0-9_]{0,62}$'")
    create constraint(:secrets, :version_is_positive, check: "current_version > 0")

    create unique_index(:secrets, [:application_id, :environment_id, :name],
             where: "environment_id IS NOT NULL",
             name: :secrets_environment_index
           )

    create unique_index(:secrets, [:application_id, :template_id, :name],
             where: "template_id IS NOT NULL",
             name: :secrets_template_index
           )

    create unique_index(:secrets, [:path])
    create index(:secrets, [:environment_id])
    create index(:secrets, [:template_id])

    create table(:secret_versions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :secret_id, references(:secrets, type: :binary_id, on_delete: :delete_all), null: false
      add :version, :integer, null: false
      add :set_by_id, references(:principals, type: :binary_id, on_delete: :restrict), null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:secret_versions, [:secret_id, :version])

    # A path whose values are to be deleted in OpenBao once the decision that deleted its secret
    # has committed, and until OpenBao has taken the deletion: a decision that rolls back drops no
    # value, and one OpenBao did not take is tried again.
    create table(:secret_deletions, primary_key: false) do
      add :path, :string, primary_key: true

      timestamps(type: :utc_datetime, updated_at: false)
    end
  end
end
