defmodule Ehos.Repo.Migrations.AddPasskeys do
  use Ecto.Migration

  # D-257 (#2898): a passkey as a second factor, with its public key and no secret, and the
  # challenges of sign-ins that a passkey answered, so that each is accepted once.
  def change do
    alter table(:second_factors) do
      # The id the authenticator gave the passkey, unique among all people's (WebAuthn, 7.1).
      add :passkey_credential_id, :binary
      # The public key, in its COSE form.
      add :passkey_public_key, :binary
      add :passkey_sign_count, :bigint
      # The person's handle that the authenticator keeps with the passkey.
      add :passkey_user_handle, :binary
      add :passkey_aaguid, :binary
      add :passkey_transports, {:array, :string}
    end

    create unique_index(:second_factors, [:passkey_credential_id])

    create constraint(:second_factors, :passkey_has_key,
             check:
               "kind <> 'passkey' OR (passkey_credential_id IS NOT NULL AND " <>
                 "passkey_public_key IS NOT NULL AND passkey_sign_count IS NOT NULL AND " <>
                 "passkey_user_handle IS NOT NULL)"
           )

    create table(:passkey_challenges, primary_key: false) do
      # SHA-256 of the challenge's bytes.
      add :challenge_hash, :binary, primary_key: true
      add :expires_at, :utc_datetime, null: false
      add :inserted_at, :utc_datetime, null: false
    end

    create index(:passkey_challenges, [:expires_at])
  end
end
