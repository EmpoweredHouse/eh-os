defmodule Ehos.Repo.Migrations.IndexAuditEventsChangesOutside do
  use Ecto.Migration

  # D-262 (#2442): each governance node reads the reports of changes made outside EHOS once a
  # minute, by the transaction that wrote them, without reading the whole record. There are few, so
  # the index is near empty.
  #
  # Built as 20261215082450's is: concurrently, outside a transaction, so every decision's insert
  # goes on while it is built; an invalid index left by a failed build dropped first; kept on a
  # rollback; built plainly in a test that migrates inside its own transaction.
  @disable_ddl_transaction true

  @index "audit_events_changes_outside_index"
  @on "(transaction) WHERE action = 'rights.change_outside'"

  def up do
    case repo().query!(
           "SELECT indisvalid FROM pg_index WHERE indexrelid = to_regclass($1::text)",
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

  defp create_index,
    do: execute("CREATE INDEX #{concurrently()}IF NOT EXISTS #{@index} ON audit_events #{@on}")

  def down, do: :ok
end
