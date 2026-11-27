defmodule Ehos.Repo.Migrations.AddEndsWithRoleBindingToDataSessions do
  use Ecto.Migration

  # D-203: whether a data session's end is its role binding's, less the clock margin, rather than
  # the time it asked or the session maximum. A session opened before this keeps its own end.
  def change do
    alter table(:data_sessions) do
      add :ends_with_role_binding, :boolean, null: false, default: false
    end
  end
end
