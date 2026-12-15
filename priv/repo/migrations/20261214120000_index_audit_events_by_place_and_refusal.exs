defmodule Ehos.Repo.Migrations.IndexAuditEventsByPlaceAndRefusal do
  use Ecto.Migration

  # #2493: the audit record, narrowed to an application, an environment or its refusals
  # (Ehos.Audit.list_events/3), walked back through the whole record by time when the matching
  # rows were few or old: 0.2 to 0.7 seconds a page at 5 million rows, for a reader of one
  # application as much as for a filter. Each index here gives one of those reads its rows in the
  # page's order; the measurements are on the issue. Each index by place leaves out the rows it
  # never serves: the one by application the platform's rows, about 40% of a record; the one by
  # environment every row that names no environment.
  #
  # Built as 20261021090001's is: concurrently, outside a transaction, so every decision's insert
  # goes on while they are built; an invalid index left by a failed build dropped first; kept on a
  # rollback; built plainly in a test that migrates inside its own transaction.
  @disable_ddl_transaction true

  @indexes [
    {"audit_events_application_id_occurred_at_id_index",
     "(application_id, occurred_at, id) WHERE application_id IS NOT NULL"},
    {"audit_events_environment_id_occurred_at_id_index",
     "(environment_id, occurred_at, id) WHERE environment_id IS NOT NULL"},
    {"audit_events_refused_index", "(occurred_at, id) WHERE outcome = 'refused'"},
    {"audit_events_application_refused_index",
     "(application_id, occurred_at, id) WHERE outcome = 'refused'"}
  ]

  def up, do: Enum.each(@indexes, &build/1)

  defp build({index, _on} = spec) do
    case repo().query!(
           "SELECT indisvalid FROM pg_index WHERE indexrelid = to_regclass($1::text)",
           [index]
         ).rows do
      [[true]] ->
        :ok

      [[false]] ->
        execute "DROP INDEX #{concurrently()}IF EXISTS #{index}"
        create_index(spec)

      [] ->
        create_index(spec)
    end
  end

  defp concurrently do
    %{rows: [[in_transaction?]]} =
      repo().query!("SELECT pg_current_xact_id_if_assigned() IS NOT NULL")

    if in_transaction?, do: "", else: "CONCURRENTLY "
  end

  defp create_index({index, on}),
    do: execute("CREATE INDEX #{concurrently()}IF NOT EXISTS #{index} ON audit_events #{on}")

  def down, do: :ok
end
