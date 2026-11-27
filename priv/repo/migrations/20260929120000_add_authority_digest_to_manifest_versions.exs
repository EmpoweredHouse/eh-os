defmodule Ehos.Repo.Migrations.AddAuthorityDigestToManifestVersions do
  use Ecto.Migration

  # D-52: each version keeps the digest of its authority form beside its own. The form is taken
  # from the stored canonical form, already sorted: without `schema` and `engine`, and with v2's
  # capabilities and roles out of `offers`. Every version stored when this first runs is a v1; a v2
  # or later is there only when the migration is run again after a rollback. No key of `needs` was
  # authority when it was written; D-135 marked the first, `egress`, and gave it to this migration
  # and to the migration of 6 October (D-76), which runs after this one and writes the column last,
  # so that a version carrying it gets on a re-run the authority digest it got on submission: under
  # `needs`, left out when empty, each host with its port, 443 when the document gives none. D-41 gave both migrations v10's `publishes`, beside `capabilities` and `roles`, and
  # `needs.subscribes`, by the names alone. The rules are written out here, not taken from the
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

  # D-175: a utility service's canonical form has no offers, and offers nothing.
  defp authority_form(%{"schema" => "ehos.manifest/v" <> _, "kind" => "service"} = canonical),
    do:
      canonical
      |> Map.delete("kind")
      |> Map.put("offers", %{"capabilities" => [], "roles" => []})
      |> authority_form()

  defp authority_form(%{"schema" => "ehos.manifest/v" <> _, "offers" => offers} = canonical) do
    canonical
    |> Map.take(~w(application contracts))
    |> Map.merge(Map.take(offers, ~w(capabilities roles publishes)))
    |> put_needs(canonical["needs"] || %{})
  end

  # D-135, D-41: the keys of `needs` that are authority, under `needs`, left out when there are
  # none. A stored canonical form leaves out an empty `publishes` and `subscribes` already.
  defp put_needs(form, needs) do
    case %{} |> put_egress(needs["egress"]) |> put_subscribes(needs["subscribes"]) do
      empty when empty == %{} -> form
      authority -> Map.put(form, "needs", authority)
    end
  end

  defp put_egress(authority, [_ | _] = egress) do
    hosts = Enum.map(egress, &%{"host" => &1["host"], "port" => Map.get(&1, "port", 443)})
    Map.put(authority, "egress", hosts)
  end

  defp put_egress(authority, _egress), do: authority

  defp put_subscribes(authority, [_ | _] = subscribes),
    do: Map.put(authority, "subscribes", Enum.map(subscribes, & &1["name"]))

  defp put_subscribes(authority, _subscribes), do: authority
end
