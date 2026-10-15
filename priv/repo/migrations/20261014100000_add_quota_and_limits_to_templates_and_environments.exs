defmodule Ehos.Repo.Migrations.AddQuotaAndLimitsToTemplatesAndEnvironments do
  use Ecto.Migration

  # D-98: a template may name a quota, merged over the chart's ephemeral one, and limits, which
  # replace the chart's; an ephemeral environment keeps what it got when it was made, as it keeps
  # its bindings, so a later change to its template moves nothing. Production has neither: the
  # chart's production quota applies to it.
  def change do
    alter table(:environment_templates) do
      add :quota, :map
      add :limits, {:array, :map}
    end

    alter table(:environments) do
      add :quota, :map
      add :limits, {:array, :map}
    end

    create constraint(:environments, :production_has_no_quota_of_its_own,
             check: "type <> 'production' OR (quota IS NULL AND limits IS NULL)"
           )
  end
end
