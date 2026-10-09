defmodule Ehos.Repo.Migrations.AddIssuedAtToSignInRefreshTokens do
  use Ecto.Migration

  # D-89: when each refresh token was issued, so the console can say when a terminal was last used.
  # A row from before this migration reads as issued when it ran.
  def change do
    alter table(:sign_in_refresh_tokens) do
      add :issued_at, :utc_datetime, null: false, default: fragment("(now() AT TIME ZONE 'utc')")
    end
  end
end
