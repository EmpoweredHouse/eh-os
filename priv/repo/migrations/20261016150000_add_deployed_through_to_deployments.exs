defmodule Ehos.Repo.Migrations.AddDeployedThroughToDeployments do
  use Ecto.Migration

  # D-110: a deployment a pipeline decided names the person it acted for as deployed_by, and the
  # deployment identity it acted through here.
  def change do
    alter table(:deployments) do
      add :deployed_through_id, references(:principals, type: :binary_id, on_delete: :restrict)
    end
  end
end
