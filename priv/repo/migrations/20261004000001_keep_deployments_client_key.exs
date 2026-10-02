defmodule Ehos.Repo.Migrations.KeepDeploymentsClientKey do
  use Ecto.Migration

  # D-64, D-68: the public half of a deployment's client key, as the operator reports it in its
  # EhosDeployment's status, which the poller copies here. Sign-in derives its clients from these
  # rows, so it never asks the cluster while a request waits.
  def change do
    alter table(:deployments) do
      add :client_key, :map
    end
  end
end
