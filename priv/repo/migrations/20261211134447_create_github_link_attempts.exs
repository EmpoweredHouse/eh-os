defmodule Ehos.Repo.Migrations.CreateGithubLinkAttempts do
  use Ecto.Migration

  # D-222: an attempt to link a GitHub account by signing in with GitHub, started from the console
  # or from `ehosctl`, which lasts ten minutes. It holds hashes only: of the state sent to GitHub,
  # and of the console session that takes it. The PKCE verifier stays in the browser's session.
  def change do
    create table(:github_link_attempts, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :person_id, references(:people, type: :binary_id, on_delete: :restrict), null: false
      add :state_hash, :binary, null: false
      # Null for an attempt `ehosctl` started, until a console session of its person takes it.
      add :session_token_hash, :binary
      add :started_by, :string, null: false
      # When the code was sent to GitHub: the grant may stay on GitHub from then on.
      add :exchange_started_at, :utc_datetime
      add :revoke_failed, :boolean, null: false, default: false
      # Null while waiting; then `linked`, or why it was refused.
      add :outcome, :string
      add :notice_seen_at, :utc_datetime
      add :expires_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create constraint(:github_link_attempts, :started_by_is_known,
             check: "started_by IN ('console', 'ehosctl')"
           )

    create constraint(:github_link_attempts, :outcome_is_known,
             check:
               "outcome IS NULL OR outcome IN ('linked', 'not_yours', 'already_linked', " <>
                 "'not_permitted', 'denied', 'github_unavailable', 'no_github_app')"
           )

    create unique_index(:github_link_attempts, [:state_hash])

    # A person holds one live attempt: a new start ends the one before.
    create unique_index(:github_link_attempts, [:person_id],
             where: "outcome IS NULL",
             name: :github_link_attempts_live_index
           )

    create index(:github_link_attempts, [:expires_at])
  end
end
