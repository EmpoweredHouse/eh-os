defmodule Ehos.Repo.Migrations.AddDataReadyAtToResourceBindings do
  use Ecto.Migration

  # D-170: when a deployment of the binding first had its data ready, which each later deployment
  # says, so that a database outside the installation that now answers for another is not given an
  # empty schema in its place. A binding used before this has none, until its next deployment.
  def change do
    alter table(:resource_bindings) do
      add :data_ready_at, :utc_datetime
    end
  end
end
