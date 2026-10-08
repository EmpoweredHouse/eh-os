defmodule Ehos.Repo.Migrations.IndexAuditEventsByActor do
  use Ecto.Migration

  # D-82: a person's own activity is read by actor, newest first, on every view of its page.
  def change do
    create index(:audit_events, [:actor_id, :occurred_at])
  end
end
