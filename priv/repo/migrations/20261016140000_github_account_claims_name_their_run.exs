defmodule Ehos.Repo.Migrations.GithubAccountClaimsNameTheirRun do
  use Ecto.Migration

  # D-110: a claim names the refused run it was made from, which the people manager who confirms it
  # is shown; a person claims an account once while the claim holds; and the runs a person may
  # claim from are found by their application, the newest first, without reading the whole record.
  def change do
    # The audit row's id, with no foreign key: the record is append-only, so the row stays, and a
    # table that referenced it would change what refuses a TRUNCATE of it (D-39).
    alter table(:github_accounts) do
      add :exchange_id, :binary_id
    end

    create unique_index(:github_accounts, [:person_id, :github_id],
             where: "removed_at IS NULL",
             name: :github_accounts_claimed_index
           )

    create index(:audit_events, [:application_id, "occurred_at DESC"],
             name: :audit_events_unlinked_runs_index,
             where:
               "action = 'deployment_identity.exchange' AND outcome = 'refused' AND reason = 'actor_unknown'"
           )
  end
end
