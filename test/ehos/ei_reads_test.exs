defmodule Ehos.EiReadsTest do
  # D-EI: the governance plane decides each read the `ei` role relays: the recipient's credential,
  # its bound, the pseudonym key pinned at the first read, and the catalog of what runs in
  # production; each decision after the credential is verified is recorded as `ei.read`.
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.EiRecipientsFixtures
  import Ehos.RateLimits
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Credentials
  alias Ehos.Deployments.Deployment
  alias Ehos.EiReads
  alias Ehos.EiRecipients

  @moduletag evidence: "D-EI"

  @fingerprint String.duplicate("a1", 32)
  @digest "sha256:" <> String.duplicate("ab", 32)

  setup :verify_on_exit!

  setup do
    stub_ei_address()
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    file = ei_recipient_fixture(admin)

    %{
      admin: admin,
      administrator: administrator,
      key_file: file,
      credential: credential(file)
    }
  end

  describe "the catalog" do
    test "lists each application in force in a production environment, and records the read", c do
      first = production()
      second = production()
      ephemeral = environment_fixture()
      ledger = submitted(c)
      office = submitted(c)
      in_ledger_first = deployed(c, ledger, first)
      in_ledger_second = deployed(c, ledger, second)
      in_office = deployed(c, office, first)
      _not_production = deployed(c, office, ephemeral)

      assert {:ok, read} = EiReads.catalog(params(c))

      recipient = %{
        id: c.key_file.recipient_id,
        name: c.key_file.recipient_name,
        pseudonymGeneration: 1
      }

      assert read.recipient == recipient
      assert read.answer.recipient == recipient

      assert Enum.filter(read.answer.applications, &(&1.name in [ledger.name, office.name])) ==
               Enum.sort_by(
                 [
                   %{
                     name: ledger.name,
                     label: ledger.name,
                     environments:
                       Enum.sort_by(
                         [
                           shown(first, in_ledger_first),
                           shown(second, in_ledger_second)
                         ],
                         & &1.name
                       )
                   },
                   %{
                     name: office.name,
                     label: office.name,
                     environments: [shown(first, in_office)]
                   }
                 ],
                 & &1.name
               )

      assert [%Event{outcome: :allowed} = event] = rows(:allowed)
      assert {event.actor_id, event.via} == {c.key_file.recipient_id, :ei}
      assert event.details == %{"kind" => "catalog", "pinned" => @fingerprint}
    end

    @tag evidence: "D-EI"
    test "shows each environment's export from the document its deployment in force carries", c do
      [exporting, paused, none] = for _ <- 1..3, do: production()
      ledger = submitted(c)
      {:ok, kept} = Ehos.EiExport.read(Ehos.EiExportFixtures.export_bytes(), "ledger")
      document_id = Ehos.EiExport.keep(ledger.version.application_id, kept)
      in_exporting = deployed(c, ledger, exporting, ei_export_document_id: document_id)
      in_paused = deployed(c, ledger, paused, ei_export_refusal: ["export document: refused"])
      in_none = deployed(c, ledger, none)

      assert {:ok, read} = EiReads.catalog(params(c))

      assert %{environments: environments} =
               Enum.find(read.answer.applications, &(&1.name == ledger.name))

      assert environments ==
               Enum.sort_by(
                 [
                   %{
                     shown(exporting, in_exporting)
                     | export: %{state: "exported", reasons: []},
                       views: 2
                   },
                   %{
                     shown(paused, in_paused)
                     | export: %{state: "paused", reasons: ["export document: refused"]}
                   },
                   shown(none, in_none)
                 ],
                 & &1.name
               )
    end

    @tag :pending_schema
    @tag evidence: "D-EI"
    test "shows the export of an application whose name holds a hyphen", c do
      exporting = production()
      application = submitted(c, "reads-")
      document = Ehos.EiExportFixtures.export_document(%{"application" => application.name})

      {:ok, kept} =
        Ehos.EiExport.read(Ehos.EiExportFixtures.export_bytes(document), application.name)

      document_id = Ehos.EiExport.keep(application.version.application_id, kept)
      in_force = deployed(c, application, exporting, ei_export_document_id: document_id)

      assert {:ok, read} = EiReads.catalog(params(c))

      assert %{environments: [environment]} =
               Enum.find(read.answer.applications, &(&1.name == application.name))

      assert environment == %{
               shown(exporting, in_force)
               | export: %{state: "exported", reasons: []},
                 views: 2
             }
    end

    test "names the recipient's own generation and nothing of other recipients", c do
      other = ei_recipient_fixture(c.admin)
      assert {:ok, %{recipient: %{id: id}}} = EiReads.catalog(params(c, credential(other)))
      assert id == other.recipient_id
    end
  end

  describe "the pseudonym key" do
    test "is pinned at the first read; another is refused, recorded with the one offered", c do
      assert EiReads.pinned_fingerprint() == nil
      assert {:ok, _read} = EiReads.catalog(params(c))
      assert EiReads.pinned_fingerprint() == @fingerprint
      assert {:ok, _read} = EiReads.catalog(params(c))

      other = String.duplicate("b2", 32)

      assert EiReads.catalog(params(c) |> Map.put("keyFingerprint", other)) ==
               {:error, :pseudonym_key_changed}

      assert EiReads.pinned_fingerprint() == @fingerprint

      assert [%Event{reason: "pseudonym_key_changed", details: details}] = rows(:refused)
      assert details == %{"kind" => "catalog", "offered" => other}
      assert [%{"pinned" => @fingerprint}, %{}] = Enum.map(rows(:allowed), & &1.details)
    end
  end

  describe "a request" do
    test "that is malformed is refused before its credential is read, and not recorded", c do
      for params <- [
            %{},
            Map.delete(params(c), "subjectToken"),
            Map.put(params(c), "keyFingerprint", String.upcase(@fingerprint)),
            Map.put(params(c), "keyFingerprint", "a1"),
            Map.put(params(c), "environment", "production"),
            Map.merge(params(c), %{"environment" => 1, "application" => "ledger"})
          ] do
        assert EiReads.catalog(params) == {:error, :invalid_request}
      end

      assert Repo.all(from e in Event, where: e.action == "ei.read") == []
    end

    test "with a credential EHOS did not issue for the role is refused, and not recorded", c do
      {:ok, for_ehos} = ehos_credential(c.administrator)

      for token <- ["not-a-credential", for_ehos.token] do
        assert EiReads.catalog(params(c, token)) == {:error, :invalid_token}
      end

      later = DateTime.add(DateTime.utc_now(), 11, :minute)
      stub(Ehos.ClockMock, :utc_now, fn -> later end)
      assert EiReads.catalog(params(c)) == {:error, :invalid_token}

      assert Repo.all(from e in Event, where: e.action == "ei.read") == []
    end

    test "is refused while the installation runs no ei role", c do
      stub_ei_address(nil)
      assert EiReads.catalog(params(c)) == {:error, :invalid_token}
    end

    test "with the credential of a key or a recipient removed since is refused, and recorded",
         c do
      kid = c.key_file.private_jwk["kid"]
      {:ok, _second} = EiRecipients.add_key(c.admin, c.key_file.recipient_id, %{})
      {:ok, _} = EiRecipients.remove_key(c.admin, c.key_file.recipient_id, kid)

      assert EiReads.catalog(params(c)) == {:error, :invalid_token}

      other = ei_recipient_fixture(c.admin)
      credential = credential(other)
      {:ok, _} = EiRecipients.remove(c.admin, other.recipient_id)

      assert EiReads.catalog(params(c, credential)) == {:error, :invalid_token}

      assert [first, second] = rows(:refused)

      assert {first.actor_id, first.reason, first.details} ==
               {c.key_file.recipient_id, "revoked", %{"kid" => kid}}

      assert {second.actor_id, second.reason} == {other.recipient_id, "revoked"}
    end

    test "for one application's export is refused while nothing is exported, recorded", c do
      asked = Map.merge(params(c), %{"environment" => "production", "application" => "ledger"})

      assert EiReads.catalog(asked) == {:error, :not_exported}

      assert [%Event{reason: "not_exported", actor_id: actor, details: details}] = rows(:refused)
      assert actor == c.key_file.recipient_id

      assert details == %{
               "kind" => "catalog",
               "environment" => "production",
               "application" => "ledger"
             }
    end

    test "past the recipient's bound is refused with when to read again, recorded", c do
      key = "ei_reads:" <> c.key_file.recipient_id
      stub_hits(%{key => {:deny, 1_500}})

      assert EiReads.catalog(params(c)) == {:error, {:rate_limited, 2}}
      assert_received {:hit, ^key, 60_000, 600, 1}
      assert [%Event{reason: "rate_limited"}] = rows(:refused)
    end
  end

  defp credential(file) do
    {:ok, issued} =
      Credentials.issue_for_recipient(
        %{id: file.recipient_id},
        "recipient:" <> file.recipient_id,
        file.private_jwk["kid"],
        ei_address()
      )

    issued.token
  end

  defp params(c, token \\ nil),
    do: %{"subjectToken" => token || c.credential, "keyFingerprint" => @fingerprint}

  defp production,
    do:
      environment_fixture(%{
        name: "prod-#{System.unique_integer([:positive])}",
        type: "production"
      })

  defp submitted(c, prefix \\ "reads") do
    name = "#{prefix}#{System.unique_integer([:positive])}"
    version = submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), name))
    %{name: name, version: version}
  end

  defp deployed(c, application, environment, export \\ []) do
    Repo.insert!(%Deployment{
      ei_export_document_id: export[:ei_export_document_id],
      ei_export_refusal: export[:ei_export_refusal],
      application_id: application.version.application_id,
      environment_id: environment.id,
      manifest_version_id: application.version.id,
      image: "registry.example/#{application.name}@" <> @digest,
      image_digest: @digest,
      manifest_digest: application.version.digest,
      authority_digest: "sha256:" <> String.duplicate("0", 64),
      names: [],
      object: "#{application.name}-#{environment.name}",
      state: :active,
      deployed_by_id: c.administrator.id
    })
  end

  defp shown(environment, deployment),
    do: %{
      name: environment.name,
      deployment: deployment.id,
      version: "sha256:abababababab",
      export: %{state: "none", reasons: []},
      views: 0,
      domain: nil
    }

  defp rows(outcome),
    do:
      Repo.all(
        from e in Event,
          where: e.action == "ei.read" and e.outcome == ^outcome,
          order_by: [e.occurred_at, e.id]
      )
end
