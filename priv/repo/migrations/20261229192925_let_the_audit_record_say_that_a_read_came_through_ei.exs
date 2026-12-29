defmodule Ehos.Repo.Migrations.LetTheAuditRecordSayThatAReadCameThroughEi do
  use Ecto.Migration

  # D-EI: the audit record names how a recipient's reads came, `via` `ei`.
  #
  # Alone in its transaction, as 20261228000319 says of this table: a decision writes its audit row
  # last, so holding this table's lock and another's at once could deadlock with one.
  #
  # Not validated here, where each decision would wait while the whole record is read: the next
  # migration validates it under a lock that lets them through.
  def up, do: known("'console', 'release', 'api', 'governance', 'ei'", validate: false)
  def down, do: known("'console', 'release', 'api', 'governance'", validate: true)

  defp known(ways, validate: validate) do
    execute("SET LOCAL lock_timeout = '5s'")
    drop constraint(:audit_events, :via_is_known)
    create constraint(:audit_events, :via_is_known, check: "via IN (#{ways})", validate: validate)
  end
end
