defmodule Ehos.Repo.Migrations.CreateGithubAccounts do
  use Ecto.Migration

  # D-110: the GitHub account a person's runs are attributed to. A person claims it from a run of
  # theirs that GitHub signed, and a people manager who is not them confirms it; only a confirmed
  # link holds the account, so a claim cannot block a colleague's.
  def change do
    create table(:github_accounts, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :person_id, references(:people, type: :binary_id, on_delete: :restrict), null: false
      add :github_id, :bigint, null: false
      add :login, :string, null: false
      add :claimed_at, :utc_datetime, null: false
      add :confirmed_at, :utc_datetime
      add :confirmed_by_id, references(:principals, type: :binary_id, on_delete: :restrict)
      add :removed_at, :utc_datetime
    end

    create constraint(:github_accounts, :github_id_is_positive, check: "github_id > 0")

    create constraint(:github_accounts, :confirmed_together,
             check: "(confirmed_at IS NULL) = (confirmed_by_id IS NULL)"
           )

    create constraint(:github_accounts, :confirmed_by_another,
             check: "confirmed_by_id IS NULL OR confirmed_by_id <> person_id"
           )

    create unique_index(:github_accounts, [:github_id],
             where: "confirmed_at IS NOT NULL AND removed_at IS NULL",
             name: :github_accounts_linked_index
           )

    create index(:github_accounts, [:person_id])
  end
end
