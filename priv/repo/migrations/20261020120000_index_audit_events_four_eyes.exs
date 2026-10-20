defmodule Ehos.Repo.Migrations.IndexAuditEventsFourEyes do
  use Ecto.Migration

  # #749: the last record of the installation's four eyes is read at every start, on the
  # Installation page and by GET /api/v1/installation, without reading the whole record; it is
  # written rarely, so the newest one can be far back.
  #
  # Built as every index on audit_events is, 20261016140001's among them. A rollback keeps the index, as 20261016140001's does: dropping it takes audit_events' exclusive
  # lock, which every decision's insert waits on.
  def up do
    execute "CREATE INDEX IF NOT EXISTS audit_events_four_eyes_index " <>
              "ON audit_events (occurred_at DESC, id DESC) " <>
              "WHERE action = 'installation.four_eyes' AND outcome = 'allowed' " <>
              "AND via = 'governance' AND actor_id IS NULL"
  end

  def down, do: :ok
end
