defmodule Ehos.Repo.Migrations.RebuildGithubAccountsAsLinksProved do
  use Ecto.Migration

  # D-222: a GitHub account is linked by signing in with GitHub, and no one confirms it. A link
  # says when it was made and how it was proved: `github_sign_in`, or `run_claim` for D-110's links
  # a people manager confirmed. A claim still waiting is withdrawn, each withdrawal recorded as
  # what the governance plane does on its own (D-39), under no principal. The table then holds
  # links only, so a claim never confirmed goes from it; the audit record keeps its history.
  def up do
    # No claim or confirmation commits between the withdrawal and the columns going. The mode the
    # ALTER takes anyway, from the start: a weaker one let a pod's `FOR UPDATE` row lock in, and
    # each side then waited for the other.
    # Every read of the table waits behind the lock while it waits, a pipeline's exchange included,
    # so it waits a few seconds at most: the migration then fails, and runs again on the next start.
    execute("SET LOCAL lock_timeout = '5s'")
    execute("LOCK TABLE github_accounts IN ACCESS EXCLUSIVE MODE")

    execute("""
    INSERT INTO audit_events (id, via, action, outcome, subject_id, details)
    SELECT gen_random_uuid(), 'governance', 'github_account.withdraw', 'allowed', person_id,
           jsonb_build_object(
             'account', id, 'github_id', github_id, 'login', login,
             'claimed_at', to_char(claimed_at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
           )
    FROM github_accounts
    WHERE confirmed_at IS NULL AND removed_at IS NULL
    """)

    execute("DELETE FROM github_accounts WHERE confirmed_at IS NULL")

    alter table(:github_accounts) do
      add :linked_at, :utc_datetime
      add :proof, :string
    end

    execute("UPDATE github_accounts SET linked_at = confirmed_at, proof = 'run_claim'")

    drop index(:github_accounts, [:github_id], name: :github_accounts_linked_index)
    drop index(:github_accounts, [:person_id, :github_id], name: :github_accounts_claimed_index)
    drop constraint(:github_accounts, :confirmed_together)

    alter table(:github_accounts) do
      modify :linked_at, :utc_datetime, null: false
      modify :proof, :string, null: false
      remove :claimed_at
      remove :confirmed_at
      remove :confirmed_by_id
      remove :exchange_id
    end

    create constraint(:github_accounts, :proof_is_known,
             check: "proof IN ('github_sign_in', 'run_claim')"
           )

    create unique_index(:github_accounts, [:github_id],
             where: "removed_at IS NULL",
             name: :github_accounts_linked_index
           )
  end

  # Back under D-110, who confirmed a link is not known: each link is a claim again, waiting for a
  # people manager, made when it was linked. The claims withdrawn are not made again.
  def down do
    drop index(:github_accounts, [:github_id], name: :github_accounts_linked_index)
    drop constraint(:github_accounts, :proof_is_known)

    alter table(:github_accounts) do
      add :claimed_at, :utc_datetime
      add :confirmed_at, :utc_datetime
      add :confirmed_by_id, references(:principals, type: :binary_id, on_delete: :restrict)
      add :exchange_id, :binary_id
    end

    execute("UPDATE github_accounts SET claimed_at = linked_at")

    alter table(:github_accounts) do
      modify :claimed_at, :utc_datetime, null: false
      remove :linked_at
      remove :proof
    end

    create constraint(:github_accounts, :confirmed_together,
             check: "(confirmed_at IS NULL) = (confirmed_by_id IS NULL)"
           )

    create unique_index(:github_accounts, [:github_id],
             where: "confirmed_at IS NOT NULL AND removed_at IS NULL",
             name: :github_accounts_linked_index
           )

    create unique_index(:github_accounts, [:person_id, :github_id],
             where: "removed_at IS NULL",
             name: :github_accounts_claimed_index
           )
  end
end
