defmodule Ehos.Repo.Migrations.AuthorityDigestWithoutProcessAndContracts do
  use Ecto.Migration

  # D-76: the authority form leaves out a capability's `process` and the top-level `contracts`, so
  # each stored version is given the authority digest of its form without them: the one the console
  # and the API show for it, and a deployment of it records. `down` gives back D-52's digests. The rules
  # are written out here, not taken from the application's modules, which may change after this
  # migration has run. No key of `needs` is authority when it is written, so none is in the form, as
  # in the migration of 29 September; the change that marks the first one gives it to both, since a
  # re-run after a rollback runs this one last. A decision recomputes the digest of the version in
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

  defp d52_authority_form(%{"schema" => "ehos.manifest/v2", "offers" => offers} = canonical) do
    canonical
    |> Map.take(~w(application contracts))
    |> Map.merge(Map.take(offers, ~w(capabilities roles)))
  end
end
