defmodule Ehos.Repo.Migrations.AddLicensingWarnings do
  use Ecto.Migration

  # D-247 (#2924): the warnings before an Enterprise license ends. One row for each person, the
  # warning they last closed; one row for each recipient's message of a warning, with its claim,
  # its tries and when it was sent. A warning is its end date (Unix seconds), its threshold and the
  # features it names, sorted.
  def change do
    create table(:licensing_warning_closes, primary_key: false) do
      add :person_id, references(:people, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :ends_at, :bigint, null: false
      add :threshold, :text, null: false
      add :features, {:array, :text}, null: false
      add :closed_at, :bigint, null: false
    end

    create table(:licensing_warning_mails, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :person_id, references(:people, type: :binary_id, on_delete: :delete_all), null: false

      add :ends_at, :bigint, null: false
      add :threshold, :text, null: false
      add :features, {:array, :text}, null: false
      add :claimed_at, :bigint
      add :tries, :integer, null: false, default: 0
      add :sent_at, :bigint
    end

    create unique_index(:licensing_warning_mails, [:ends_at, :threshold, :features, :person_id],
             name: :licensing_warning_mails_message_index
           )
  end
end
