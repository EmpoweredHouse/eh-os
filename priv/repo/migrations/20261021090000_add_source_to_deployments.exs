defmodule Ehos.Repo.Migrations.AddSourceToDeployments do
  use Ecto.Migration

  # D-129: where a deployment came from, beside its digest: the GitHub run its credential was
  # exchanged for, or what its deployer stated; nil for one made before, or with neither.
  def change do
    alter table(:deployments) do
      add :source, :map
    end
  end
end
