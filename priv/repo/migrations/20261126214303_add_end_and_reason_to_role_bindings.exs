defmodule Ehos.Repo.Migrations.AddEndAndReasonToRoleBindings do
  use Ecto.Migration

  # D-203: a role binding of ehos.data_reader or ehos.data_writer in a production environment has an
  # end and its binder's reason, and no other has either. The watch reads the ended ones by the
  # partial index.
  def change do
    alter table(:role_bindings) do
      add :expires_at, :utc_datetime
      add :reason, :text
    end

    create constraint(:role_bindings, :role_bindings_end_with_reason,
             check: "(expires_at IS NULL) = (reason IS NULL)"
           )

    create index(:role_bindings, [:expires_at], where: "expires_at IS NOT NULL")
  end
end
