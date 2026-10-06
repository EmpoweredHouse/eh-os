defmodule Ehos.Repo.AuthorityDigestWithoutProcessMigrationTest do
  # Rolls migrations back to before this one and forward again, inside the test's transaction.
  # The DDL locks the tables it touches until the transaction ends, so no other test may run beside
  # it.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures

  alias Ehos.Applications.{Application, Manifest, ManifestVersion}

  @moduletag evidence: "D-76"

  @version 20_261_006_000_001

  @contracts [%{"name" => "ledger.entries", "version" => "3a084adae5da", "digest" => "sha256:0"}]

  # Each run loads the migration's file again, which redefines its module.
  setup do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)
  end

  test "a version stored under D-52 is given D-76's authority digest, and keeps its digest and document" do
    person = person_fixture()
    application = Repo.insert!(%Application{name: "ledger"})

    parsed =
      for path <- ~w(ledger ledger.v2) do
        "test/support/fixtures/manifests/#{path}.json"
        |> File.read!()
        |> Jason.decode!()
        |> Map.put("contracts", @contracts)
        |> Jason.encode!()
        |> Manifest.parse()
        |> elem(1)
      end

    versions =
      for parsed <- parsed do
        Repo.insert!(%ManifestVersion{
          application_id: application.id,
          digest: parsed.digest,
          authority_digest: d52_authority_digest(parsed.canonical),
          canonical: parsed.canonical,
          submitted_by_id: person.id
        })
      end

    migrate(:down)
    migrate(:up)

    for {version, parsed} <- Enum.zip(versions, parsed) do
      stored = Repo.get!(ManifestVersion, version.id)
      assert stored.digest == parsed.digest
      assert stored.canonical == parsed.canonical
      assert stored.authority_digest == parsed.authority_digest
      refute stored.authority_digest == version.authority_digest
    end

    # Rolled back, each is given D-52's digest again.
    migrate(:down)

    for version <- versions,
        do:
          assert(
            Repo.get!(ManifestVersion, version.id).authority_digest == version.authority_digest
          )
  end

  # D-52's authority form, as the migration of 29 September writes it out.
  defp d52_authority_digest(canonical) do
    authority =
      case Jason.decode!(canonical) do
        %{"schema" => "ehos.manifest/v1"} = document ->
          Map.take(document, ~w(application contracts capabilities roles))

        %{"offers" => offers} = document ->
          document
          |> Map.take(~w(application contracts))
          |> Map.merge(Map.take(offers, ~w(capabilities roles)))
      end

    Manifest.digest(Jcs.encode(authority))
  end

  defp migrate(:down) do
    Ecto.Migrator.run(Repo, :down, to: @version, log: false, migration_lock: false)
  end

  defp migrate(:up) do
    Ecto.Migrator.run(Repo, :up, all: true, log: false, migration_lock: false)
  end
end
