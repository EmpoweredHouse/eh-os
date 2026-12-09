defmodule Ehos.Repo.Migrations.TakeParkedRequestsInsertedAtInUtc do
  use Ecto.Migration

  # #2172: a request about a parked message is no longer written an hour after its decision, an
  # hour the database's clock counts in UTC. The column is a timestamp without a time zone, in
  # UTC: its clock is read in UTC, not in the session's time zone, which a database EHOS does not
  # run may set otherwise, as for deployments (20261016120500). A row lives an hour at most, so the
  # rows written before need no change.
  def change do
    execute(
      "ALTER TABLE parked_requests ALTER COLUMN inserted_at SET DEFAULT timezone('UTC', clock_timestamp())",
      "ALTER TABLE parked_requests ALTER COLUMN inserted_at SET DEFAULT clock_timestamp()"
    )
  end
end
