defmodule Ehos.Repo.Migrations.IndexAuditEventsByActor do
  use Ecto.Migration

  # D-82: a person's own activity is read by actor, newest first, on every view of its page.
  #
  # A rollback keeps the index. Dropping it takes audit_events' exclusive lock, which every
  # decision's insert waits on, and deadlocked the tests that roll the schema back and forth beside
  # them; an index left on a schema rolled back changes nothing, and creating it again is skipped.
  def up do
    execute "CREATE INDEX IF NOT EXISTS audit_events_actor_id_occurred_at_id_index " <>
              "ON audit_events (actor_id, occurred_at, id)"
  end

  def down, do: :ok
end
