defmodule Ehos.Repo.Migrations.AddGrantToRoleBindings do
  use Ecto.Migration

  # D-112, #798: a binding a person made through their application's workload keeps the rule it
  # was made under, the role of theirs whose `may_grant` names it, and that workload. A binding
  # made in the console or by `ehosctl` keeps neither. A workload is never removed while the record
  # may name it (Ehos.Workloads), so its key restricts.
  #
  # It was merged as 20261021090000, which 20261021090000_add_source_to_deployments.exs has too,
  # and Ecto refuses a version twice, so it moved here. A database that ran it under that version
  # has what it adds already, so each part is added only when it is not there.
  def up do
    alter table(:role_bindings) do
      add_if_not_exists :granted_under, :string
      add_if_not_exists :granted_through_id, :binary_id
    end

    create_if_not_exists index(:role_bindings, [:granted_through_id])

    add_constraint(
      "role_bindings_granted_through_id_fkey",
      "FOREIGN KEY (granted_through_id) REFERENCES workloads(id)"
    )

    add_constraint(
      "granted_through_needs_a_rule",
      "CHECK (granted_through_id IS NULL OR granted_under IS NOT NULL)"
    )
  end

  # PostgreSQL adds no constraint only if it is not there.
  defp add_constraint(name, definition) do
    execute """
    DO $$
    BEGIN
      IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = '#{name}' AND conrelid = 'role_bindings'::regclass
      ) THEN
        ALTER TABLE role_bindings ADD CONSTRAINT #{name} #{definition};
      END IF;
    END
    $$
    """
  end

  def down do
    drop constraint(:role_bindings, :granted_through_needs_a_rule)
    drop constraint(:role_bindings, :role_bindings_granted_through_id_fkey)
    drop index(:role_bindings, [:granted_through_id])

    alter table(:role_bindings) do
      remove :granted_through_id
      remove :granted_under
    end
  end
end
