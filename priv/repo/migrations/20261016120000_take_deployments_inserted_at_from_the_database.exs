defmodule Ehos.Repo.Migrations.TakeDeploymentsInsertedAtFromTheDatabase do
  use Ecto.Migration

  # A deployment's time comes from the database's clock, as an audit event's does, so an
  # application's history, which lists both newest first, orders them by one clock. The
  # application's clock can run milliseconds apart from the database's, and a refusal recorded
  # just after a deployment then sorted before it.
  #
  # Both columns are timestamps without a time zone, in UTC: clock_timestamp() is read in UTC, not
  # in the session's time zone, which a database EHOS does not run may set otherwise.
  def change do
    execute(
      "ALTER TABLE deployments ALTER COLUMN inserted_at SET DEFAULT timezone('UTC', clock_timestamp())",
      "ALTER TABLE deployments ALTER COLUMN inserted_at DROP DEFAULT"
    )

    execute(
      "ALTER TABLE audit_events ALTER COLUMN occurred_at SET DEFAULT timezone('UTC', clock_timestamp())",
      "ALTER TABLE audit_events ALTER COLUMN occurred_at SET DEFAULT clock_timestamp()"
    )
  end
end
