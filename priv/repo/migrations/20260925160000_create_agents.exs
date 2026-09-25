defmodule Ehos.Repo.Migrations.CreateAgents do
  use Ecto.Migration

  def change do
    # D-37: an agent shares its principal's id, as a person does, and belongs to the person who
    # owns it. Its bindings may never add up to more than its owner holds (FM-18).
    create table(:agents, primary_key: false) do
      add :id, references(:principals, type: :binary_id, on_delete: :restrict), primary_key: true
      add :name, :string, null: false
      add :owner_id, references(:people, type: :binary_id, on_delete: :restrict), null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:agents, [:owner_id, :name])
  end
end
