defmodule Ehos.Repo.Migrations.IndexWhatNamesAnEnvironment do
  use Ecto.Migration

  # D-58: removing an environment asks whether a role binding or a version in force names it, while
  # it holds the environment's row. Neither table has an index that starts with the environment.
  def change do
    create index(:role_bindings, [:environment_id])
    create index(:versions_in_force, [:environment_id])
  end
end
