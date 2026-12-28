defmodule Ehos.Repo.AuthorityDigestWithoutProcessMigrationTest do
  # Rolls migrations back to before this one and forward again, inside the test's transaction.
  # The DDL locks the tables it touches until the transaction ends, so no other test may run beside
  # it.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures

  alias Ehos.Applications.{Application, Manifest, ManifestVersion}
  alias Ehos.Audit.Event

  @moduletag evidence: "D-76"

  @version 20_261_006_000_001

  @contracts [%{"name" => "ledger.entries", "version" => "3a084adae5da", "digest" => "sha256:0"}]

  # Each run loads the migration's file again, which redefines its module.
  setup do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)
  end

  # D-135: an ehos.manifest/v6 whose hosts are authority, one with its port left out.
  @egress [
    %{"host" => "test.registry.example.org", "port" => 8443},
    %{"host" => "registry.example.org"}
  ]

  test "a version stored under D-52 is given D-76's authority digest, and keeps its digest and document" do
    person = person_fixture()
    application = Repo.insert!(%Application{name: "ledger"})

    documents =
      for path <- ~w(ledger ledger.v2) do
        "test/support/fixtures/manifests/#{path}.json"
        |> File.read!()
        |> Jason.decode!()
        |> Map.put("contracts", @contracts)
      end

    v6 =
      documents
      |> List.last()
      |> Map.merge(%{"schema" => "ehos.manifest/v6", "ehos_yaml" => "ehos.yaml/v5"})
      |> put_in(["needs", "egress"], @egress)

    # D-41: an ehos.manifest/v10 that publishes and subscribes, beside its hosts.
    v10 =
      v6
      |> Map.put("schema", "ehos.manifest/v10")
      |> put_in(["offers", "publishes"], [
        %{
          "name" => "ledger.entry_recorded.v1",
          "fields" => [%{"name" => "entry_id", "type" => "id"}]
        }
      ])
      |> put_in(["needs", "subscribes"], [
        %{"name" => "billing.paid.v1", "consumers" => ["ledger.entries:inbox:paid"]}
      ])

    # D-175: a utility service's, whose canonical form has no offers.
    service = %{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "kind" => "service",
      "application" => "ledger",
      "serves" => [%{"name" => "http", "port" => 8080}],
      "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
    }

    parsed =
      for document <- documents ++ [v6, v10, service] do
        document |> Jason.encode!() |> Manifest.parse() |> elem(1)
      end

    assert %{"needs" => %{"egress" => [_, _]}} = Enum.at(parsed, 2).authority

    assert %{"publishes" => [_], "needs" => %{"egress" => [_, _], "subscribes" => [_]}} =
             Enum.at(parsed, 3).authority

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

    # The decision that submits a version, so its trace is due no report as the migrations that made
    # both go (D-262).
    Repo.insert!(%Event{via: :console, action: "manifest.submit", outcome: :allowed})

    migrate(:down)
    migrate(:up)

    for {version, parsed} <- Enum.zip(versions, parsed) do
      stored = Repo.get!(ManifestVersion, version.id)
      assert stored.digest == parsed.digest
      assert stored.canonical == parsed.canonical
      assert stored.authority_digest == parsed.authority_digest
      # A utility service names no contract and offers no process, so its digests are one.
      if Manifest.kind(parsed.manifest) == :application,
        do: refute(stored.authority_digest == version.authority_digest)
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

        %{"kind" => "service"} = document ->
          document
          |> Map.take(~w(application))
          |> Map.merge(%{"capabilities" => [], "roles" => []})

        %{"offers" => offers} = document ->
          document
          |> Map.take(~w(application contracts))
          |> Map.merge(Map.take(offers, ~w(capabilities roles publishes)))
          |> put_needs(document["needs"] || %{})
      end

    Manifest.digest(Jcs.encode(authority))
  end

  # D-135 gave both migrations the hosts, each with its port; D-41 the names subscribed to.
  defp put_needs(authority, needs) do
    hosts =
      for host <- needs["egress"] || [],
          do: %{"host" => host["host"], "port" => Map.get(host, "port", 443)}

    names = for subscription <- needs["subscribes"] || [], do: subscription["name"]

    case Map.reject(%{"egress" => hosts, "subscribes" => names}, fn {_key, list} -> list == [] end) do
      empty when empty == %{} -> authority
      kept -> Map.put(authority, "needs", kept)
    end
  end

  defp migrate(:down) do
    Ecto.Migrator.run(Repo, :down, to: @version, log: false, migration_lock: false)
  end

  defp migrate(:up) do
    Ecto.Migrator.run(Repo, :up, all: true, log: false, migration_lock: false)
  end
end
