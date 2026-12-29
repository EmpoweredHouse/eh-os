defmodule Ehos.Repo.Migrations.AddRoleChangesNotices do
  use Ecto.Migration

  # D-267: when many role changes through an application in an environment were last logged and
  # mailed. It holds the ids alone, as the audit record does, and the watch deletes old rows.
  def change do
    create table(:role_changes_notices, primary_key: false) do
      add :application_id, :binary_id, primary_key: true
      add :environment_id, :binary_id, primary_key: true
      add :logged_at, :utc_datetime_usec
      add :mailed_at, :utc_datetime_usec
    end
  end
end
