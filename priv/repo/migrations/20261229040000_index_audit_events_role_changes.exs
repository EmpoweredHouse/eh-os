defmodule Ehos.Repo.Migrations.IndexAuditEventsRoleChanges do
  use Ecto.Migration

  # D-267: each role changed through an application counts the person's changes of the last 24 hours
  # under the role bindings' lock. Without this index the count read every decision of the person,
  # and a program can make 300,000 in a day: 65 ms in a record of 5 million, 0.03 ms with it. The
  # condition is that of `Ehos.Grants`, which its test holds to the index.
  #
  # Built as 20261214120000's are: concurrently, outside a transaction, so every decision's insert
  # goes on while it is built; an invalid index left by a failed build dropped first; kept on a
  # rollback; built plainly in a test that migrates inside its own transaction.
  @disable_ddl_transaction true

  @index "audit_events_role_changes_index"
  @on "(actor_id, application_id, environment_id, occurred_at) " <>
        "WHERE outcome = 'allowed' AND (action = 'role_binding.revoke' OR " <>
        "(action = 'role_binding.grant' AND details->>'bound' = 'now'))"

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
