defmodule Ehos.Repo.Migrations.AddEmailChangesAndMailboxCodes do
  use Ecto.Migration

  # D-257 (#2778): a change of email address waits for both mailboxes, and a people manager's code
  # stands in for a mailbox the person lost.
  def up do
    create table(:person_email_changes, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :person_id, references(:people, type: :binary_id, on_delete: :delete_all), null: false
      add :old_email, :citext, null: false
      add :new_email, :citext, null: false
      # SHA-256 of each link's token; the tokens themselves are only in the mail.
      add :old_token, :binary, null: false
      add :new_token, :binary, null: false
      add :old_confirmed_at, :utc_datetime
      add :new_confirmed_at, :utc_datetime

      timestamps(type: :utc_datetime, updated_at: false)
    end

    # One change waits for each person: a new request replaces it.
    create unique_index(:person_email_changes, [:person_id])
    create unique_index(:person_email_changes, [:old_token])
    create unique_index(:person_email_changes, [:new_token])

    create table(:person_mailbox_codes, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :person_id, references(:people, type: :binary_id, on_delete: :delete_all), null: false
      add :purpose, :string, null: false
      # SHA-256 of the code, which EHOS shows once to the people manager who gives it.
      add :code_hash, :binary, null: false
      add :given_by_id, :binary_id
      add :expires_at, :utc_datetime, null: false
      add :used_at, :utc_datetime

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:person_mailbox_codes, [:person_id, :purpose])

    # A link mailed to the new address alone, before both mailboxes confirmed a change, would
    # change it on its own: those links end, and the person asks again.
    execute "DELETE FROM people_tokens WHERE context LIKE 'change:%'"
  end

  def down do
    drop table(:person_mailbox_codes)
    drop table(:person_email_changes)
  end
end
