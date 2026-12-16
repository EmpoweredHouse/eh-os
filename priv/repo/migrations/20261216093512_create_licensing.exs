defmodule Ehos.Repo.Migrations.CreateLicensing do
  use Ecto.Migration

  # D-212 (#2589): what an installation keeps of its licenses. Its own Ed25519 key pair, made at
  # its first start, whose thumbprint is its identifier; the licenses it holds, each as it was
  # signed; the keys and licenses revoked after its release was built; and a version that every
  # write raises in its transaction, so each governance node learns cheaply that something changed.
  def change do
    create table(:licensing_installation_key, primary_key: false) do
      # One row: the installation has one identity.
      add :id, :boolean, primary_key: true, default: true
      add :kid, :text, null: false
      add :private_jwk, :map, null: false
      add :inserted_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    create constraint(:licensing_installation_key, :one_row, check: "id")

    create table(:licenses, primary_key: false) do
      add :jti, :text, primary_key: true
      add :token, :text, null: false
      add :edition, :text, null: false
      add :iat, :bigint, null: false
      add :nbf, :bigint, null: false
      add :exp, :bigint

      add :installed_by_id, references(:principals, type: :binary_id, on_delete: :nilify_all)

      add :inserted_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    create constraint(:licenses, :edition_is_known, check: "edition IN ('ce', 'ee')")
    create constraint(:licenses, :token_is_short, check: "char_length(token) <= 16000")

    create table(:license_revocations, primary_key: false) do
      # `kid` for a signing key, `jti` for one license.
      add :kind, :text, primary_key: true
      add :value, :text, primary_key: true
      # A revoked EE license's end, after which, and a day's margin, its row may go; none for a
      # key or a CE license, which stay revoked for good.
      add :exp, :bigint
      add :inserted_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    create constraint(:license_revocations, :kind_is_known, check: "kind IN ('kid', 'jti')")

    create table(:licensing_version, primary_key: false) do
      add :id, :boolean, primary_key: true, default: true
      add :version, :bigint, null: false, default: 0
      # The latest `exp` of an EE license the installation ever held, so the console still says
      # that the EE license lapsed once its row is dropped a day after it.
      add :ee_exp, :bigint
    end

    create constraint(:licensing_version, :one_row, check: "id")

    execute "INSERT INTO licensing_version (id, version) VALUES (true, 0)", ""
  end
end
