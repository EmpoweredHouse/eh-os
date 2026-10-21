defmodule Ehos.Repo.Migrations.AddSourceToDeployments do
  use Ecto.Migration

  # D-129: where a deployment came from, beside its digest: the GitHub run its credential was
  # exchanged for, or what its deployer stated; nil for one made before, or with neither.
  #
  # It was 20261021090000, which AddGrantToRoleBindings also was, and Ecto refuses to migrate a
  # database with two migrations of one version. A database may have run either under that
  # version, so each now has a version of its own and adds only what is not there yet.
  # Ecto cannot reverse add_if_not_exists, so the way back is written.
  def up do
    alter table(:deployments) do
      add_if_not_exists :source, :map
    end
  end

  def down do
    alter table(:deployments) do
      remove :source
    end
  end
end
