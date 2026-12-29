defmodule Ehos.Repo.Migrations.LetTheAuditRecordSayThatAReadCameThroughEi do
  use Ecto.Migration

  # D-EI: the audit record names how a recipient's reads came, `via` `ei`.
  #
  # Alone in its transaction, as 20261228000319 says of this table: a decision writes its audit row
  # last, so holding this table's lock and another's at once could deadlock with one.
  def up, do: known("'console', 'release', 'api', 'governance', 'ei'")
  def down, do: known("'console', 'release', 'api', 'governance'")

  defp known(ways) do
    execute("SET LOCAL lock_timeout = '5s'")
    drop constraint(:audit_events, :via_is_known)
    create constraint(:audit_events, :via_is_known, check: "via IN (#{ways})")
  end
end
