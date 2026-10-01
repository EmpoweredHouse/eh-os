defmodule Ehos.Repo.Migrations.CreateSignInRefreshTokens do
  use Ecto.Migration

  # D-64: refresh tokens by hash, in families, for Ehos.SignIn.RefreshStore; the families revoked
  # for good; and the client assertions already accepted, so none is accepted twice.
  def change do
    create table(:sign_in_refresh_tokens, primary_key: false) do
      add :token_hash, :string, primary_key: true
      add :family_id, :string, null: false
      add :generation, :integer, null: false
      add :data, :map, null: false
      add :expires_at, :bigint, null: false
      add :consumed, :boolean, null: false, default: false
      add :consumed_at, :bigint
      add :successor, :map
    end

    create unique_index(:sign_in_refresh_tokens, [:family_id, :generation])
    create index(:sign_in_refresh_tokens, [:expires_at])

    create table(:sign_in_revoked_families, primary_key: false) do
      add :family_id, :string, primary_key: true
      add :revoked_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    create table(:sign_in_client_assertions, primary_key: false) do
      add :client_id, :string, null: false
      add :jti, :string, null: false
      add :expires_at, :bigint, null: false
    end

    create unique_index(:sign_in_client_assertions, [:client_id, :jti])
    create index(:sign_in_client_assertions, [:expires_at])
  end
end
