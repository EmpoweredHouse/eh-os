defmodule Ehos.Repo.Migrations.RemoveEnvironmentsAndBoundTheirNames do
  use Ecto.Migration

  def up do
    # D-58: a removed environment keeps its row, which the audit record references, and its name is
    # free again: only environments that are not removed must have different names. The index
    # keeps its name, so the changeset's unique_constraint still recognises it.
    alter table(:environments) do
      add :removed_at, :utc_datetime
    end

    drop unique_index(:environments, [:name])
    create unique_index(:environments, [:name], where: "removed_at IS NULL")

    # D-55: the namespace is `ehos-env-<name>`, a DNS label of at most 63 characters, so a name has
    # at most 54 from now on. NOT VALID: a longer name made before is not refused retroactively.
    execute """
    ALTER TABLE environments
      ADD CONSTRAINT name_fits_a_namespace CHECK (length(name) <= 54) NOT VALID
    """
  end

  def down do
    execute "ALTER TABLE environments DROP CONSTRAINT name_fits_a_namespace"

    drop unique_index(:environments, [:name])
    create unique_index(:environments, [:name])

    alter table(:environments) do
      remove :removed_at
    end
  end
end
