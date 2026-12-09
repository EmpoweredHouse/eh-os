defmodule Ehos.Repo.Migrations.TakeParkedRequestsInsertedAtInUtc do
  use Ecto.Migration

  # #2172: a request about a parked message is no longer written an hour after its decision, an
  # hour the database's clock counts in UTC. The column is a timestamp without a time zone, in
  # UTC: its clock is read in UTC, not in the session's time zone, which a database EHOS does not
  # run may set otherwise, as for deployments (20261016120500). The rows written before took the
  # session's time zone, and are read in it once into UTC.
  def up do
    execute(
      "ALTER TABLE parked_requests ALTER COLUMN inserted_at SET DEFAULT timezone('UTC', clock_timestamp())"
    )

    execute("UPDATE parked_requests SET inserted_at = timezone('UTC', inserted_at::timestamptz)")
  end

  def down do
    execute("UPDATE parked_requests SET inserted_at = inserted_at AT TIME ZONE 'UTC'")
    execute("ALTER TABLE parked_requests ALTER COLUMN inserted_at SET DEFAULT clock_timestamp()")
  end
end
