defmodule Ehos.Repo.Migrations.AuthorityDigestWithoutProcessAndContracts do
  use Ecto.Migration

  # D-76: the authority form leaves out a capability's `process` and the top-level `contracts`, so
  # each stored version is given the authority digest of its form without them: the one the console
  # and the API show for it, and a deployment of it records. `down` gives back D-52's digests. The rules
  # are written out here, not taken from the application's modules, which may change after this
  # migration has run. No key of `needs` was authority when it was written; D-135 marked the first,
  # `egress`, and gave it to this migration and to the one of 29 September, since a re-run after a
  # rollback runs this one last: under `needs`, left out when empty, each host with its port, 443
  # when the document gives none. D-41 gave both migrations v10's `publishes`, beside `capabilities` and
  # `roles`, and `needs.subscribes`, by the names alone. A decision recomputes the digest of the version in
  # force from its document (`Applications.authority_change/2`), so a stale column decides nothing,
  # and a version submitted again is given the digest of the rules in force. No stored manifest digest or canonical form changes, and a deployment's
  # `authority_digest` stays as it was recorded.
  def up, do: recompute(&authority_form/1)

  def down, do: recompute(&d52_authority_form/1)

  defp recompute(form) do
    # One row at a time, since a canonical form can be 1 MiB.
    for [id] <- repo().query!("SELECT id FROM manifest_versions").rows do
      %{rows: [[canonical]]} =
        repo().query!("SELECT canonical FROM manifest_versions WHERE id = $1", [id])

      repo().query!("UPDATE manifest_versions SET authority_digest = $1 WHERE id = $2", [
        canonical |> Jason.decode!() |> form.() |> digest(),
        id
      ])
    end
  end

  defp digest(authority) do
    "sha256:" <> Base.encode16(:crypto.hash(:sha256, Jcs.encode(authority)), case: :lower)
  end

  defp authority_form(canonical) do
    canonical
    |> d52_authority_form()
    |> Map.delete("contracts")
    |> Map.update!("capabilities", fn capabilities ->
      Enum.map(capabilities, &Map.delete(&1, "process"))
    end)
  end

  defp d52_authority_form(%{"schema" => "ehos.manifest/v1"} = canonical),
    do: Map.take(canonical, ~w(application contracts capabilities roles))

  # D-175: a utility service's canonical form has no offers, and offers nothing.
  defp d52_authority_form(%{"schema" => "ehos.manifest/v" <> _, "kind" => "service"} = canonical),
    do:
      canonical
      |> Map.delete("kind")
      |> Map.put("offers", %{"capabilities" => [], "roles" => []})
      |> d52_authority_form()

  defp d52_authority_form(%{"schema" => "ehos.manifest/v" <> _, "offers" => offers} = canonical) do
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
