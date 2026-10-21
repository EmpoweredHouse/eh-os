defmodule Ehos.Repo.Migrations.AddGrantToRoleBindings do
  use Ecto.Migration

  # D-112, #798: a binding a person made through their application's workload keeps the rule it
  # was made under, the role of theirs whose `may_grant` names it, and that workload. A binding
  # made in the console or by `ehosctl` keeps neither. A workload is never removed while the record
  # may name it (Ehos.Workloads), so its key restricts.
  def change do
    alter table(:role_bindings) do
      add :granted_under, :string
      add :granted_through_id, references(:workloads, type: :binary_id)
    end

    create index(:role_bindings, [:granted_through_id])

    create constraint(:role_bindings, :granted_through_needs_a_rule,
             check: "granted_through_id IS NULL OR granted_under IS NOT NULL"
           )
  end
end
