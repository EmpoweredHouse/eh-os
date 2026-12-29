defmodule Ehos.Repo.Migrations.AddSecondFactorCover do
  use Ecto.Migration

  # D-257, amended for #2961: when the cover of the Enterprise feature `required_second_factor`
  # ends, and each renewal after an end. Licensing writes the end in each write of licenses; with
  # no row, the requirement covers everyone. `day_at_end` keeps the requirement's day as it stood at
  # the end, once a later day replaces it, since whom the requirement still covers depends on it.
  # Each renewal is claimed once, by the node that mails the people it newly covers.
  def change do
    create table(:second_factor_cover, primary_key: false) do
      add :id, :boolean, primary_key: true, default: true
      add :covered_until, :utc_datetime
      add :day_at_end, :date

      timestamps(type: :utc_datetime)
    end

    create constraint(:second_factor_cover, :one_row, check: "id")

    create table(:second_factor_renewals) do
      add :lapsed_at, :utc_datetime, null: false
      add :renewed_at, :utc_datetime, null: false
      add :day_at_end, :date
      add :mailed_at, :utc_datetime
    end
  end
end
