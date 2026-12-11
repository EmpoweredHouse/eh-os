defmodule Ehos.Repo.Migrations.AddVerifierHashToGithubLinkAttempts do
  use Ecto.Migration

  # D-222: the callback checks the PKCE verifier before EHOS sends GitHub the code, so a wrong one
  # is refused and its code never exchanged. The column holds the verifier's SHA-256, the S256
  # challenge GitHub sees anyway; null until a console session takes the attempt.
  def change do
    alter table(:github_link_attempts) do
      add :verifier_hash, :binary
    end
  end
end
