defmodule Ehos.Repo.Migrations.LetAnEnvironmentHaveAQuotaOfItsOwn do
  use Ecto.Migration

  # D-143 (#1013): an environment that is not ephemeral may be given a quota and limits of its own,
  # through EHOS, merged over the chart's. Nil is still the chart's.
  def up do
    drop constraint(:environments, :production_has_no_quota_of_its_own)
  end

  # Refused while a production environment holds a quota of its own: clearing it first is a
  # decision (`environment_quota.set`), not a rollback's.
  def down do
    create constraint(:environments, :production_has_no_quota_of_its_own,
             check: "type <> 'production' OR (quota IS NULL AND limits IS NULL)"
           )
  end
end
