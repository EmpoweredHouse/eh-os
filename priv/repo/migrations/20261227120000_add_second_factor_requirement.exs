defmodule Ehos.Repo.Migrations.AddSecondFactorRequirement do
  use Ecto.Migration

  # D-257 (#2952): the day from which every person needs a second factor. At most one row: the
  # requirement is on while it exists, and turning it off deletes it. It keeps who set it last.
  def change do
    create table(:second_factor_requirement, primary_key: false) do
      add :id, :boolean, primary_key: true, default: true
      add :starts_on, :date, null: false
      add :set_by_id, references(:people, type: :binary_id, on_delete: :nilify_all)

      timestamps(type: :utc_datetime)
    end

    create constraint(:second_factor_requirement, :one_row, check: "id")
  end
end
