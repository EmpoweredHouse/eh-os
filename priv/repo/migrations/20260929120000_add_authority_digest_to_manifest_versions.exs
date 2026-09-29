defmodule Ehos.Repo.Migrations.AddAuthorityDigestToManifestVersions do
  use Ecto.Migration

  # D-52: each version keeps the digest of its authority form beside its own. Every version stored
  # before this is an ehos.manifest/v1, whose authority form is its stored canonical form, already
  # sorted, without `schema` and `engine`. It is computed here by D-52's rules written out, not by
  # the application's modules, which may change after this migration has run. No stored digest or
  # canonical form changes.
  def up do
    alter table(:manifest_versions) do
      add :authority_digest, :string
    end

    flush()

    for [id, canonical] <- repo().query!("SELECT id, canonical FROM manifest_versions").rows do
      repo().query!("UPDATE manifest_versions SET authority_digest = $1 WHERE id = $2", [
        authority_digest(Jason.decode!(canonical)),
        id
      ])
    end

    alter table(:manifest_versions) do
      modify :authority_digest, :string, null: false
    end
  end

  def down do
    alter table(:manifest_versions) do
      remove :authority_digest
    end
  end

  defp authority_digest(%{"schema" => "ehos.manifest/v1"} = canonical) do
    authority = Map.take(canonical, ~w(application contracts capabilities roles))
    "sha256:" <> Base.encode16(:crypto.hash(:sha256, Jcs.encode(authority)), case: :lower)
  end
end
