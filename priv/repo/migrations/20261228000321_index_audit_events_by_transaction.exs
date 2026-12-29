defmodule Ehos.Repo.Migrations.IndexAuditEventsByTransaction do
  use Ecto.Migration

  # D-266 (#2442): two indexes on the transaction that wrote an audit row, neither of which holds a
  # row written before there was one. By the first, the database looks for the decision that explains
  # a change of rights, as each such change commits. It leaves the reports out, or a change of many
  # rows would read each report it had written so far for each row. By the second, each governance
  # node reads the reports once a minute.
  #
  # Made before anything traces a change, and built as 20261215082450's is: concurrently, outside a
  # transaction, so every decision's insert goes on while it is built; an invalid index left by a
  # failed build dropped first; kept on a rollback; built plainly in a test that migrates inside its
  # own transaction.
  @disable_ddl_transaction true

  @indexes [
    {"audit_events_allowed_transaction_index",
     "(transaction) WHERE transaction IS NOT NULL AND outcome = 'allowed' AND action <> 'rights.change_outside'"},
    {"audit_events_changes_outside_index", "(transaction) WHERE action = 'rights.change_outside'"}
  ]

  def up do
    for {name, on} <- @indexes do
      case repo().query!(
             "SELECT indisvalid FROM pg_index WHERE indexrelid = to_regclass($1::text)",
             [name]
           ).rows do
        [[true]] ->
          :ok

        [[false]] ->
          execute "DROP INDEX #{concurrently()}IF EXISTS #{name}"
          create_index(name, on)

        [] ->
          create_index(name, on)
      end
    end
  end

  defp concurrently do
    %{rows: [[in_transaction?]]} =
      repo().query!("SELECT pg_current_xact_id_if_assigned() IS NOT NULL")

    if in_transaction?, do: "", else: "CONCURRENTLY "
  end

  defp create_index(name, on),
    do: execute("CREATE INDEX #{concurrently()}IF NOT EXISTS #{name} ON audit_events #{on}")

  def down, do: :ok
end
