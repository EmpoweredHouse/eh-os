defmodule Ehos.Repo.Migrations.AddSessionConnectionsToResources do
  use Ecto.Migration

  # D-149: how many connections people's database sessions may take on an instance, which the
  # chart names and EHOS registers; 10, the chart's default, until the next registration.
  def change do
    alter table(:resources) do
      add :session_connections, :integer, null: false, default: 10
    end
  end
end
