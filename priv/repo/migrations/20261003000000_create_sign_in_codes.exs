defmodule Ehos.Repo.Migrations.CreateSignInCodes do
  use Ecto.Migration

  # D-64: authorization codes, by hash, for Ehos.SignIn.CodeStore.
  def change do
    create table(:sign_in_codes, primary_key: false) do
      add :code_hash, :string, primary_key: true
      # The grant's context while the code is unspent; NULL once a redemption took it.
      add :data, :map
      add :expires_at, :bigint, null: false
      # What a completed redemption issued, so that a reused code revokes it.
      add :consumed_meta, :map
    end

    create index(:sign_in_codes, [:expires_at])
  end
end
