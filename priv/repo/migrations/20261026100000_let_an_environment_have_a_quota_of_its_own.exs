defmodule Ehos.Repo.Migrations.LetAnEnvironmentHaveAQuotaOfItsOwn do
  use Ecto.Migration

  # D-143 (#1013): an environment that is not ephemeral may be given a quota and limits of its own,
  # through EHOS, merged over the chart's. Nil is still the chart's.
  def change do
    drop constraint(:environments, :production_has_no_quota_of_its_own,
           check: "type <> 'production' OR (quota IS NULL AND limits IS NULL)"
         )
  end
end
