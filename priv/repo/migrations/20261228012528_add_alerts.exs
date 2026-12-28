defmodule Ehos.Repo.Migrations.AddAlerts do
  use Ecto.Migration

  # D-263 (#2840): a row for each server of the governance plane, written each minute, by which the
  # next one finds a restart outside an upgrade; and one row for each kind of alert, with when it
  # was last logged and mailed.
  def change do
    create table(:governance_servers, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :pod, :text, null: false
      add :started_at, :utc_datetime_usec, null: false
      add :alive_at, :utc_datetime_usec, null: false
      add :alive_since, :utc_datetime_usec, null: false
      add :stopped_at, :utc_datetime_usec
      add :back_at, :utc_datetime_usec
      add :told_at, :utc_datetime_usec
    end

    create table(:alert_notices, primary_key: false) do
      add :kind, :text, primary_key: true
      add :logged_at, :utc_datetime_usec
      add :mailed_at, :utc_datetime_usec
      add :claimed_at, :utc_datetime_usec
    end
  end
end
