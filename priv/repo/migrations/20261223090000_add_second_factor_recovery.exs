defmodule Ehos.Repo.Migrations.AddSecondFactorRecovery do
  use Ecto.Migration

  # D-257 (#2851): after someone else removed a person's second factors, no sign-in starts a
  # session until the person sets a new password; and, where EHOS sends no mail, the changes to a
  # person's factors that the console tells them at their next sign-in.
  def change do
    alter table(:people) do
      add :new_password_required_at, :utc_datetime
    end

    create table(:second_factor_notices, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :person_id, references(:people, type: :binary_id, on_delete: :delete_all), null: false
      add :change, :string, null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:second_factor_notices, [:person_id])
  end
end
