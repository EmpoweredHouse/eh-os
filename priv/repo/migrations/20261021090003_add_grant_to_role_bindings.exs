defmodule Ehos.Repo.Migrations.AddGrantToRoleBindings do
  use Ecto.Migration

  # D-112, #798: a binding a person made through their application's workload keeps the rule it
  # was made under, the role of theirs whose `may_grant` names it, and that workload. A binding
  # made in the console or by `ehosctl` keeps neither. A workload is never removed while the record
  # may name it (Ehos.Workloads), so its key restricts.
  #
  # It was 20261021090000, which AddSourceToDeployments also was, and Ecto refuses to migrate a
  # database with two migrations of one version. A database may have run either under that
  # version, so each now has a version of its own and adds only what is not there yet.
  def up do
    # PostgreSQL's own IF NOT EXISTS, which skips a column's key with the column; Ecto's adds the
    # key apart, and fails where the column, and so the key, is there.
    execute("""
    ALTER TABLE role_bindings
      ADD COLUMN IF NOT EXISTS granted_under varchar(255),
      ADD COLUMN IF NOT EXISTS granted_through_id uuid REFERENCES workloads(id)
    """)

    create_if_not_exists index(:role_bindings, [:granted_through_id])

    execute("""
    DO $$
    BEGIN
      IF NOT EXISTS (
        SELECT FROM pg_constraint
        WHERE conname = 'granted_through_needs_a_rule'
          AND conrelid = 'role_bindings'::regclass
      ) THEN
        ALTER TABLE role_bindings ADD CONSTRAINT granted_through_needs_a_rule
          CHECK (granted_through_id IS NULL OR granted_under IS NOT NULL);
      END IF;
    END
    $$
    """)
  end

  def down do
    drop constraint(:role_bindings, :granted_through_needs_a_rule)
    drop index(:role_bindings, [:granted_through_id])

    alter table(:role_bindings) do
      remove :granted_through_id
      remove :granted_under
    end
  end
end
