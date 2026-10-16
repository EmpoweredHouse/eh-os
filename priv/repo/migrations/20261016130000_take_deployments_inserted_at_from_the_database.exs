defmodule Ehos.Repo.Migrations.TakeDeploymentsInsertedAtFromTheDatabase do
  use Ecto.Migration

  # A deployment's time comes from the database's clock, as an audit event's does, so an
  # application's history, which lists both newest first, orders them by one clock. The
  # application's clock can run milliseconds apart from the database's, and a refusal recorded
  # just after a deployment then sorted before it.
  #
  # These columns are timestamps without a time zone, in UTC: the clock is read in UTC, not in the
  # session's time zone, which a database EHOS does not run may set otherwise. A revoked sign-in
  # family's time had the same flaw and is read the same way.
  def change do
    execute(
      "ALTER TABLE deployments ALTER COLUMN inserted_at SET DEFAULT timezone('UTC', clock_timestamp())",
      "ALTER TABLE deployments ALTER COLUMN inserted_at DROP DEFAULT"
    )

    execute(
      "ALTER TABLE audit_events ALTER COLUMN occurred_at SET DEFAULT timezone('UTC', clock_timestamp())",
      "ALTER TABLE audit_events ALTER COLUMN occurred_at SET DEFAULT clock_timestamp()"
    )

    execute(
      "ALTER TABLE sign_in_revoked_families ALTER COLUMN revoked_at SET DEFAULT timezone('UTC', now())",
      "ALTER TABLE sign_in_revoked_families ALTER COLUMN revoked_at SET DEFAULT now()"
    )
  end
end
