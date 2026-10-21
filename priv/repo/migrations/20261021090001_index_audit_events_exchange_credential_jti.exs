defmodule Ehos.Repo.Migrations.IndexAuditEventsExchangeCredentialJti do
  use Ecto.Migration

  # D-129: a pipeline's deployment finds the exchange that issued its credential by the credential's
  # jti, without reading the whole record.
  #
  # The index is built concurrently, outside a transaction, so every decision's insert into
  # audit_events goes on while it is built; the migration lock is PostgreSQL's advisory lock
  # (config/config.exs), which needs no transaction. A concurrent build that failed leaves an
  # invalid index behind, which IF NOT EXISTS would keep, so one is dropped first.
  #
  # A rollback keeps the index, as 20261016140001's does: dropping it takes audit_events' exclusive
  # lock, which every decision's insert waits on.
  @disable_ddl_transaction true

  @index "audit_events_exchange_credential_jti_index"

  def up do
    %{num_rows: invalid} =
      repo().query!(
        "SELECT 1 FROM pg_index JOIN pg_class ON pg_class.oid = pg_index.indexrelid " <>
          "WHERE pg_class.relname = $1 AND NOT pg_index.indisvalid",
        [@index]
      )

    if invalid > 0, do: execute("DROP INDEX CONCURRENTLY IF EXISTS #{@index}")

    execute "CREATE INDEX CONCURRENTLY IF NOT EXISTS #{@index} " <>
              "ON audit_events ((details->>'credential_jti')) " <>
              "WHERE action = 'deployment_identity.exchange' AND outcome = 'allowed'"
  end

  def down, do: :ok
end
