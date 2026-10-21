defmodule Ehos.Repo.Migrations.AddGrantToRoleBindings do
  use Ecto.Migration

  # D-112, #798: a binding a person made through their application's workload keeps the rule it
  # was made under, the role of theirs whose `may_grant` names it, and that workload. A binding
  # made in the console or by `ehosctl` keeps neither. A removed workload leaves the rule, which
  # still says how the role was given.
  def change do
    alter table(:role_bindings) do
      add :granted_under, :string
      add :granted_through_id, references(:workloads, type: :binary_id, on_delete: :nilify_all)
    end

    create constraint(:role_bindings, :granted_through_needs_a_rule,
             check: "granted_through_id IS NULL OR granted_under IS NOT NULL"
           )
  end
end
