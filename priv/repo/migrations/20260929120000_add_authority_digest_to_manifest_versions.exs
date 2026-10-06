defmodule Ehos.Repo.Migrations.AddAuthorityDigestToManifestVersions do
  use Ecto.Migration

  # D-52: each version keeps the digest of its authority form beside its own. The form is taken
  # from the stored canonical form, already sorted: without `schema` and `engine`, and with v2's
  # capabilities and roles out of `offers`. Every version stored when this first runs is a v1; a v2
  # is there only when the migration is run again after a rollback. No key of `needs` is authority
  # when it is written, so none is in the form. The change that marks the first one must give this
  # migration that key too, or a v2 carrying it and stored meanwhile would get another authority
  # digest on a re-run than on submission; and it must give it to the migration of 6 October
  # (D-76), which runs after this one and writes the column last. The rules are written out here, not taken from the
  # application's modules, which may change after this migration has run. No stored digest or
  # canonical form changes.
  def up do
    alter table(:manifest_versions) do
      add :authority_digest, :string
    end

    flush()

    # One row at a time, since a canonical form can be 1 MiB.
    for [id] <- repo().query!("SELECT id FROM manifest_versions").rows do
      %{rows: [[canonical]]} =
        repo().query!("SELECT canonical FROM manifest_versions WHERE id = $1", [id])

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

  defp authority_digest(canonical) do
    authority = canonical |> authority_form() |> Jcs.encode()
    "sha256:" <> Base.encode16(:crypto.hash(:sha256, authority), case: :lower)
  end

  defp authority_form(%{"schema" => "ehos.manifest/v1"} = canonical),
    do: Map.take(canonical, ~w(application contracts capabilities roles))

  defp authority_form(%{"schema" => "ehos.manifest/v2", "offers" => offers} = canonical) do
    canonical
    |> Map.take(~w(application contracts))
    |> Map.merge(Map.take(offers, ~w(capabilities roles)))
  end
end
