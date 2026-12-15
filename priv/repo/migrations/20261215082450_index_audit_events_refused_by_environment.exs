defmodule Ehos.Repo.Migrations.IndexAuditEventsRefusedByEnvironment do
  use Ecto.Migration

  # #2510: a reader bound in one environment who asks for refusals only waited while EHOS walked
  # through the whole environment's decisions, or the application's refusals, before it knew the
  # page was empty: 3 ms as a custom plan and 120 to 400 ms as a generic plan, for an environment of
  # 50,000 decisions and no refusals in a record of 5.2 million. This index gives that read its rows
  # in the page's order with the application and the environment fixed: 0.02 ms in both plans. It
  # leaves out the refusals that name no environment, which no read through it serves: 4 MB at 5.2
  # million rows, against 9.5 MB with them. The measurements are on the issue.
  #
  # Built as 20261214120000's are: concurrently, outside a transaction, so every decision's insert
  # goes on while it is built; an invalid index left by a failed build dropped first; kept on a
  # rollback; built plainly in a test that migrates inside its own transaction.
  @disable_ddl_transaction true

  @index "audit_events_application_environment_refused_index"
  @on "(application_id, environment_id, occurred_at, id) " <>
        "WHERE outcome = 'refused' AND environment_id IS NOT NULL"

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
