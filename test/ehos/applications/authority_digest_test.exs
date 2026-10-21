defmodule Ehos.Applications.AuthorityDigestTest do
  # D-52's confirmation: a version's authority digest, and what activating one changes.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Manifest
  alias Ehos.Audit.Event

  @moduletag evidence: "D-52"

  @v1 "test/support/fixtures/manifests/ledger.json"
  @v2 "test/support/fixtures/manifests/ledger.v2.json"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{scope: Scope.for_person(administrator), environment: environment_fixture()}
  end

  defp read(path), do: path |> File.read!() |> Jason.decode!()

  defp submit(scope, document) do
    {:ok, version, _outcome} = Applications.submit_manifest(scope, Jason.encode!(document))
    version
  end

  defp activation(version) do
    Repo.one!(
      from e in Event,
        where: e.action == "manifest.activate" and e.outcome == :allowed,
        where: fragment("?->>'digest' = ?", e.details, ^version.digest)
    )
  end

  test "a version stores its authority digest, and a v1 and a v2 that offer the same share it",
       %{scope: scope} do
    v1 = submit(scope, read(@v1))
    v2 = submit(scope, read(@v2))

    {:ok, parsed} = @v2 |> File.read!() |> Manifest.parse()
    assert v2.authority_digest == parsed.authority_digest
    assert v1.authority_digest == v2.authority_digest
    refute v1.digest == v2.digest
    assert v1.application_id == v2.application_id
  end

  test "a version that changes only serves or health changes no one's authority when activated",
       %{scope: scope, environment: environment} do
    first = submit(scope, read(@v2))
    {:ok, _} = Applications.activate(scope, first, environment)
    roles = Applications.roles_in_force(first.application_id, environment.id)

    for {changed, index} <-
          Enum.with_index([
            put_in(read(@v2), ["serves", Access.at(0), "port"], 8080),
            put_in(read(@v2), ["health", "ready"], "/ready")
          ]) do
      version = submit(scope, changed)
      refute version.digest == first.digest
      assert version.authority_digest == first.authority_digest

      application = Applications.get_application_by_name("ledger")

      {:ok, review} =
        Applications.review(scope, application, version.id, environment.id)

      assert review.authority == "unchanged"
      assert review.diff == Applications.diff(nil, %{"capabilities" => [], "roles" => []})

      {:ok, _} = Applications.activate(scope, version, environment)
      assert Applications.roles_in_force(version.application_id, environment.id) == roles

      event = activation(version)
      assert event.details["authority"] == "unchanged", "change #{index}"
      assert event.details["diff"]["roles_grown"] == %{}
    end
  end

  test "a role that gains a capability changes the authority digest, and the review shows it first",
       %{scope: scope, environment: environment} do
    first = submit(scope, read(@v1))
    {:ok, _} = Applications.activate(scope, first, environment)

    grown =
      put_in(read(@v2), ["offers", "roles", Access.at(1), "capabilities"], [
        "ledger.flag_entry",
        "ledger.record_entry"
      ])

    version = submit(scope, grown)
    refute version.authority_digest == first.authority_digest

    application = Applications.get_application_by_name("ledger")
    {:ok, review} = Applications.review(scope, application, version.id, environment.id)

    assert review.authority == "changed"
    assert review.diff.roles_grown == [{"ledger.clerk", ["ledger.flag_entry"]}]

    # Nothing changes until it is activated.
    assert Applications.roles_in_force(first.application_id, environment.id)["ledger.clerk"] ==
             ["ledger.record_entry"]

    {:ok, _} = Applications.activate(scope, version, environment)

    assert Applications.roles_in_force(first.application_id, environment.id)["ledger.clerk"] ==
             ["ledger.flag_entry", "ledger.record_entry"]

    event = activation(version)
    assert event.details["authority"] == "changed"
    assert event.details["authority_digest"] == version.authority_digest
    assert event.details["diff"]["roles_grown"] == %{"ledger.clerk" => ["ledger.flag_entry"]}
  end

  @tag evidence: "D-112"
  test "a role that may grant another changes the authority digest, and the review shows it first",
       %{scope: scope, environment: environment} do
    first = submit(scope, read(@v2))
    {:ok, _} = Applications.activate(scope, first, environment)

    ruled =
      read(@v2)
      |> Map.put("schema", "ehos.manifest/v5")
      |> put_in(["offers", "roles", Access.at(1), "may_grant"], ["ledger.auditor"])

    version = submit(scope, ruled)
    refute version.authority_digest == first.authority_digest

    application = Applications.get_application_by_name("ledger")
    {:ok, review} = Applications.review(scope, application, version.id, environment.id)

    assert review.authority == "changed"
    assert review.diff.grants_widened == [{"ledger.clerk", ["ledger.auditor"]}]
    assert review.diff.roles_grown == []

    {:ok, _} = Applications.activate(scope, version, environment)

    event = activation(version)
    assert event.details["authority"] == "changed"
    assert event.details["diff"]["grants_widened"] == %{"ledger.clerk" => ["ledger.auditor"]}
    assert event.details["diff"]["grants_narrowed"] == %{}
  end

  # D-76: a governance plane still on older rules during a rollout can store a version after the
  # migration has recomputed the column.
  @tag evidence: "D-76"
  test "a stale stored authority digest decides nothing, and is replaced when the version is submitted again",
       %{scope: scope, environment: environment} do
    first = submit(scope, read(@v1))
    {:ok, _} = Applications.activate(scope, first, environment)

    Repo.update_all(from(v in Applications.ManifestVersion, where: v.id == ^first.id),
      set: [authority_digest: "sha256:written-under-d52"]
    )

    version = submit(scope, read(@v2))
    {:ok, _} = Applications.activate(scope, version, environment)
    assert activation(version).details["authority"] == "unchanged"

    again = submit(scope, read(@v1))
    assert again.id == first.id
    assert again.authority_digest == version.authority_digest

    assert Repo.get!(Applications.ManifestVersion, first.id).authority_digest ==
             version.authority_digest
  end

  test "a v2 in force grants the roles its offers name", %{scope: scope, environment: environment} do
    version = submit(scope, read(@v2))
    {:ok, _} = Applications.activate(scope, version, environment)

    assert Applications.roles_in_force(version.application_id, environment.id) == %{
             "ledger.auditor" => ["ledger.flag_entry"],
             "ledger.clerk" => ["ledger.record_entry"]
           }

    assert Applications.roles(version) == Applications.roles(read(@v1))
  end
end
