defmodule Ehos.Repo.Migrations.AddSecondFactorKeyCheck do
  use Ecto.Migration

  # D-257, #2831: one row, a fixed text encrypted with the key of second factors when the first
  # phone is added. A phone is added only under a key that reads it.
  def change do
    create table(:second_factor_key_checks, primary_key: false) do
      add :id, :boolean, primary_key: true, default: true
      add :check, :binary, null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create constraint(:second_factor_key_checks, :only_one, check: "id")
  end
end
