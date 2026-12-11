defmodule Ehos.Repo.Migrations.CheckGithubLinkVerifiersAndIndexNotices do
  use Ecto.Migration

  # D-222: the callback checks the PKCE verifier before EHOS sends GitHub the code, so a wrong one
  # is refused and its code never exchanged. The column holds the verifier's SHA-256, the S256
  # challenge GitHub sees anyway; null until a console session takes the attempt.
  def change do
    alter table(:github_link_attempts) do
      add :verifier_hash, :binary
    end

    # A person holds one attempt whose code was not sent to GitHub: a new start ends it, and
    # leaves one whose code was sent to its exchange.
    drop index(:github_link_attempts, [:person_id],
           unique: true,
           where: "outcome IS NULL",
           name: :github_link_attempts_live_index
         )

    create unique_index(:github_link_attempts, [:person_id],
             where: "outcome IS NULL AND exchange_started_at IS NULL",
             name: :github_link_attempts_live_index
           )

    # A person's notices of a grant left on GitHub, which their page reads and each start bounds;
    # few rows match.
    create index(:github_link_attempts, [:person_id],
             where: "revoke_failed AND notice_seen_at IS NULL",
             name: :github_link_attempts_unseen_notices_index
           )

    # The links a claim proved, which GitHub's first answer through the app removes: empty from
    # then on, so each later answer finds them without reading every link ever removed.
    create index(:github_accounts, [:id],
             where: "proof = 'run_claim' AND removed_at IS NULL",
             name: :github_accounts_run_claim_index
           )
  end
end
