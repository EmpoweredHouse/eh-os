defmodule Ehos.Repo.Migrations.AddInForceDeploymentToPromotions do
  use Ecto.Migration

  # D-146, #1012: a version in force is a manifest version, which deployments of several images
  # share, so a promotion keeps the deployment active in production when it was asked for, which
  # its review compares the candidate with. Nil for one asked for before, or with nothing running.
  def change do
    alter table(:promotions) do
      add :in_force_deployment_id,
          references(:deployments, type: :binary_id, on_delete: :restrict)
    end

    # Its foreign key restricts deleting a deployment, which looks for promotions naming it.
    create index(:promotions, [:in_force_deployment_id],
             where: "in_force_deployment_id IS NOT NULL"
           )
  end
end
