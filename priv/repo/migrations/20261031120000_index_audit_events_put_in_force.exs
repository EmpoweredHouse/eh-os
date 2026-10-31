defmodule Ehos.Repo.Migrations.IndexAuditEventsPutInForce do
  use Ecto.Migration

  # #1129: an application's Roles tab says how the version in force in each environment came there,
  # from the latest allowed activation, deployment or promotion approval there
  # (Ehos.Applications.overview/2). Without this index each read walked back through the
  # environment's whole record, sign-ins and exchanges included, to find it.
  #
  # Built as 20261021090001's is: concurrently, outside a transaction, an invalid index left by a
  # failed build dropped first, and kept on a rollback.
  @disable_ddl_transaction true

  @index "audit_events_put_in_force_index"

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
              "ON audit_events (application_id, environment_id, occurred_at DESC, id DESC) " <>
              "WHERE outcome = 'allowed' AND " <>
              "action IN ('manifest.activate', 'deployment.deploy', 'promotion.approve')"
  end

  def down, do: :ok
end
