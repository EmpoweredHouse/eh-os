defmodule Ehos.Repo.Migrations.CreatePrincipalsEnvironmentsAndRoleBindings do
  use Ecto.Migration

  # D-37: every principal is a row in `principals`, and a person's id is their principal's id.
  def up do
    create table(:principals, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :kind, :string, null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create constraint(:principals, :kind_is_known, check: "kind IN ('person', 'agent')")

    # The people invited before principals existed keep their ids, so their sessions and links
    # still work.
    execute """
    INSERT INTO principals (id, kind, inserted_at)
    SELECT id, 'person', inserted_at FROM people
    """

    execute """
    ALTER TABLE people
      ADD CONSTRAINT people_id_fkey FOREIGN KEY (id) REFERENCES principals (id) ON DELETE RESTRICT
    """

    create table(:environments, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string, null: false
      add :type, :string, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:environments, [:name])

    # The name is the `EhosEnvironment`'s metadata.name and part of a credential's audience, so it
    # is a DNS label (RFC 1123), as Ehos.Environments.Environment validates.
    create constraint(:environments, :name_is_a_dns_label,
             check: "name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$' AND length(name) <= 63"
           )

    create constraint(:environments, :type_is_known, check: "type IN ('production', 'ephemeral')")

    # D-31: principal × role × scope. Only the whole platform exists as a scope until applications
    # do (step 3), which adds the scope's columns.
    create table(:role_bindings, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :principal_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      add :role, :string, null: false
      # Who made the binding. Empty when the release command made it (D-37).
      add :granted_by_id, references(:principals, type: :binary_id, on_delete: :restrict)

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:role_bindings, [:principal_id, :role])
    create index(:role_bindings, [:role])
  end

  def down do
    drop table(:role_bindings)
    drop table(:environments)
    execute "ALTER TABLE people DROP CONSTRAINT people_id_fkey"
    drop table(:principals)
  end
end
