defmodule Ehos.Repo.Migrations.IndexAuditEventsGrantsBySubject do
  use Ecto.Migration

  # #830: the page refusing a sign-in names who last granted the person a role there through an
  # application (Ehos.Grants.last_granted_by/3). Any person signed in can be refused again and
  # again, and without this index each refusal read back through the application's whole record.
  #
  # Built as 20261021090001's is: concurrently, outside a transaction, an invalid index left by a
  # failed build dropped first, and kept on a rollback.
  @disable_ddl_transaction true

  @index "audit_events_grants_by_subject_index"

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

  defp create_index do
    execute "CREATE INDEX #{concurrently()}IF NOT EXISTS #{@index} " <>
              "ON audit_events (subject_id, application_id, environment_id, occurred_at DESC) " <>
              "WHERE action = 'role_binding.grant' AND outcome = 'allowed'"
  end

  def down, do: :ok
end
