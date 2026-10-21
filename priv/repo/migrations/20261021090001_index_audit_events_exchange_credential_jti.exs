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
  # lock, which every decision's insert waits on. Run again after one, the index is there and
  # valid, and nothing is built.
  #
  # A test that migrates inside its own transaction, where CONCURRENTLY is refused, builds it
  # plainly: no one else writes in that transaction. That transaction has written already, the
  # tables it migrated, so it holds a transaction id; a statement on its own, as here otherwise,
  # holds none.
  @disable_ddl_transaction true

  @index "audit_events_exchange_credential_jti_index"

  def up do
    case repo().query!(
           "SELECT pg_index.indisvalid FROM pg_index " <>
             "JOIN pg_class ON pg_class.oid = pg_index.indexrelid WHERE pg_class.relname = $1",
           [@index]
         ).rows do
      [[true]] ->
        :ok

      [[false]] ->
        execute "DROP INDEX #{concurrently()}IF EXISTS #{@index}"
        create_index()

      [] ->
        create_index()
    end
  end

  defp concurrently do
    %{rows: [[in_transaction?]]} =
      repo().query!("SELECT pg_current_xact_id_if_assigned() IS NOT NULL")

    if in_transaction?, do: "", else: "CONCURRENTLY "
  end

  defp create_index do
    execute "CREATE INDEX #{concurrently()}IF NOT EXISTS #{@index} " <>
              "ON audit_events ((details->>'credential_jti')) " <>
              "WHERE action = 'deployment_identity.exchange' AND outcome = 'allowed'"
  end

  def down, do: :ok
end
