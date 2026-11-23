defmodule Ehos.Repo.Migrations.AddGoneToResources do
  use Ecto.Migration

  # D-192: a database outside the installation that the chart marks gone for good, as the last
  # install or upgrade registered it. Nothing new is bound to it.
  def change do
    alter table(:resources) do
      add :gone, :boolean, null: false, default: false
    end
  end
end
