defmodule Ehos.Repo.Migrations.AddSecondFactors do
  use Ecto.Migration

  # D-257 (#2828): a person's second factors, their recovery codes, and the count of wrong codes
  # from an app in a row after each kind of first factor.
  def change do
    create table(:second_factors, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :person_id, references(:people, type: :binary_id, on_delete: :delete_all), null: false
      add :kind, :string, null: false
      add :name, :string, null: false
      # The secret a phone shares with EHOS, encrypted with the key of the second factor.
      add :totp_secret, :binary
      add :totp_last_step, :bigint

      # To the microsecond: a person's factors are listed in the order they were added.
      timestamps(type: :utc_datetime_usec)
    end

    create index(:second_factors, [:person_id])

    create constraint(:second_factors, :totp_has_secret,
             check: "kind <> 'totp' OR (totp_secret IS NOT NULL AND totp_last_step IS NOT NULL)"
           )

    create table(:second_factor_recovery_codes, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :person_id, references(:people, type: :binary_id, on_delete: :delete_all), null: false
      # SHA-256 of the code, which EHOS shows once to the person.
      add :code_hash, :binary, null: false
      add :used_at, :utc_datetime

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:second_factor_recovery_codes, [:person_id, :code_hash])

    create table(:second_factor_wrong_codes, primary_key: false) do
      add :person_id, references(:people, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :first_factor, :string, primary_key: true
      add :count, :integer, null: false

      timestamps(type: :utc_datetime, inserted_at: false)
    end
  end
end
