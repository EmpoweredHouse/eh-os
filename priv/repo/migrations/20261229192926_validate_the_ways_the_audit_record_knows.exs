defmodule Ehos.Repo.Migrations.ValidateTheWaysTheAuditRecordKnows do
  use Ecto.Migration

  # D-EI: the check the previous migration changed, validated while decisions are recorded.
  def up do
    execute "ALTER TABLE audit_events VALIDATE CONSTRAINT via_is_known"
  end

  # A constraint once validated stays so; the previous migration's down replaces it.
  def down, do: :ok
end
