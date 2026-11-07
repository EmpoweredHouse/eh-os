defmodule Ehos.Repo.Migrations.AddTemplateOriginToRoleBindings do
  use Ecto.Migration

  # D-161, rules 3 and 5: a role binding made from an environment template's role entries keeps the
  # template as its origin, and an ephemeral environment is marked once it got them, so it gets
  # them when its first version is in force and never again.
  def up do
    alter table(:role_bindings) do
      add :from_template_id,
          references(:environment_templates, type: :binary_id, on_delete: :restrict)
    end

    create index(:role_bindings, [:from_template_id], where: "from_template_id IS NOT NULL")

    alter table(:environments) do
      add :template_role_bindings_at, :utc_datetime
    end

    # An environment with a version in force already had its first one: it gets nothing later.
    execute """
    UPDATE environments e SET template_role_bindings_at = now()
    WHERE e.type = 'ephemeral'
      AND EXISTS (SELECT 1 FROM versions_in_force v WHERE v.environment_id = e.id)
    """
  end

  def down do
    alter table(:environments) do
      remove :template_role_bindings_at
    end

    drop index(:role_bindings, [:from_template_id])

    alter table(:role_bindings) do
      remove :from_template_id
    end
  end
end
