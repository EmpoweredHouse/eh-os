defmodule Ehos.Repo.Migrations.IndexAuditEventsExchangeCredentialJti do
  use Ecto.Migration

  # D-129: a pipeline's deployment finds the exchange that issued its credential by the credential's
  # jti, without reading the whole record.
  #
  # A rollback keeps the index, as 20261016140001's does: dropping it takes audit_events' exclusive
  # lock, which every decision's insert waits on.
  def up do
    execute "CREATE INDEX IF NOT EXISTS audit_events_exchange_credential_jti_index " <>
              "ON audit_events ((details->>'credential_jti')) " <>
              "WHERE action = 'deployment_identity.exchange' AND outcome = 'allowed'"
  end

  def down, do: :ok
end
