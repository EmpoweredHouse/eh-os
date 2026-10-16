defmodule Ehos.Repo.Migrations.IndexAuditEventsUnlinkedRuns do
  use Ecto.Migration

  # D-110: the runs a person may claim a GitHub account from are found by their application, the
  # newest first, without reading the whole record.
  #
  # A rollback keeps the index, as 20261008000002's does: dropping it takes audit_events' exclusive
  # lock, which every decision's insert waits on.
  def up do
    execute "CREATE INDEX IF NOT EXISTS audit_events_unlinked_runs_index " <>
              "ON audit_events (application_id, occurred_at DESC) " <>
              "WHERE action = 'deployment_identity.exchange' AND outcome = 'refused' " <>
              "AND reason = 'actor_unknown'"
  end

  def down, do: :ok
end
