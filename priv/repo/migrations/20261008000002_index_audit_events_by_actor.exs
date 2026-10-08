defmodule Ehos.Repo.Migrations.IndexAuditEventsByActor do
  use Ecto.Migration

  # D-82: a person's own activity is read by actor, newest first, on every view of its page. Built
  # in the migration's transaction, as every migration here is, so that the tests that roll the
  # schema back and forth can: the record is small on every installation so far, and a build that
  # holds its inserts for long is a decision for when one is not.
  def change do
    create index(:audit_events, [:actor_id, :occurred_at, :id])
  end
end
