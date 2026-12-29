defmodule Ehos.EiReadsTest do
  # D-EI: the governance plane decides each read the `ei` role relays: the recipient's credential,
  # its bound, the pseudonym key pinned at the first read, and the catalog of what runs in
  # production; each decision after the credential is verified is recorded as `ei.read`.
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  import Ehos.DomainFeedFixtures,
    only: [activated: 2, deployment: 3, exports: 2, exports: 3, feed: 1, graph: 2, item: 2]

  import Ehos.EiRecipientsFixtures
  import Ehos.RateLimits
  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Builds.Build
  alias Ehos.Credentials
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.DomainFeed.{RenderImpl, RenderMock}
  alias Ehos.EiExport
  alias Ehos.EiExport.ExportDocument
  alias Ehos.EiExportFixtures
  alias Ehos.EiReads
  alias Ehos.EiReads.PseudonymFingerprint
  alias Ehos.EiRecipients
  alias Ehos.EiRecipients.Recipient
  alias Ehos.Environments.Environment

  @moduletag evidence: "D-EI"

  @fingerprint String.duplicate("a1", 32)
  # The key of a role whose Secret was lost and made again.
  @other String.duplicate("b2", 32)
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
    test "lists each application that exports in a production environment, and records the read",
         c do
      first = production()
      second = production()
      ephemeral = environment_fixture()
      ledger = submitted(c)
      office = submitted(c)
      in_ledger_first = deployed(c, ledger, first, exporting(ledger))
      in_ledger_second = deployed(c, ledger, second, exporting(ledger))
      in_office = deployed(c, office, first, exporting(office))
      _not_production = deployed(c, office, ephemeral, exporting(office))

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
    test "shows an environment's export, or that it is paused, and no environment without one",
         c do
      [exporting, paused, none] = for _ <- 1..3, do: production()
      ledger = submitted(c)
      in_exporting = deployed(c, ledger, exporting, exporting(ledger))
      # EHOS's reasons quote the document, and with it names that no contract let leave.
      quoting = "export document: /views/1/title: names secret_note, which is not a field"
      in_paused = deployed(c, ledger, paused, ei_export_refusal: [quoting])
      _in_none = deployed(c, ledger, none)

      assert {:ok, read} = EiReads.catalog(params(c))

      assert {:ok, _valid} =
               read.answer
               |> Jason.encode!()
               |> Jason.decode!()
               |> JSV.validate(described("Catalog"))

      assert %{environments: environments} =
               Enum.find(read.answer.applications, &(&1.name == ledger.name))

      assert environments ==
               Enum.sort_by(
                 [
                   shown(exporting, in_exporting),
                   %{
                     shown(paused, in_paused)
                     | export: %{state: "paused", reasons: ["refused"]},
                       views: 0
                   }
                 ],
                 & &1.name
               )
    end

    # A contract that marks no read model for EI brings no export document.
    @tag evidence: "D-EI"
    test "does not name an application that exports nothing", c do
      silent = submitted(c)
      deployed(c, silent, production())

      assert {:ok, read} = EiReads.catalog(params(c))
      refute Enum.any?(read.answer.applications, &(&1.name == silent.name))
    end

    @tag evidence: "D-EI"
    test "shows the export of an application whose name holds a hyphen", c do
      exporting = production()
      application = submitted(c, "reads-")
      in_force = deployed(c, application, exporting, exporting(application))

      assert {:ok, read} = EiReads.catalog(params(c))

      assert %{environments: [environment]} =
               Enum.find(read.answer.applications, &(&1.name == application.name))

      assert environment == shown(exporting, in_force)
    end

    # It names every application, and a document can be of a megabyte.
    test "counts the views that leave, and reads no export document", c do
      production = production()
      ledger = submitted(c)
      in_force = deployed(c, ledger, production, exporting(ledger))
      test = self()
      handler = "catalog-#{System.unique_integer([:positive])}"

      :ok =
        :telemetry.attach(
          handler,
          [:ehos, :repo, :query],
          fn _event, _measured, meta, _config ->
            if self() == test, do: send(test, {:query, meta.source, meta.query})
          end,
          nil
        )

      on_exit(fn -> :telemetry.detach(handler) end)

      assert {:ok, read} = EiReads.catalog(params(c))

      assert %{environments: [environment]} =
               Enum.find(read.answer.applications, &(&1.name == ledger.name))

      assert environment == %{shown(production, in_force) | views: 2}
      assert_received {:query, "ei_export_documents", sql}
      refute sql =~ ~s("document")
      refute_received {:query, "ei_export_documents", _another}
    end

    test "names the recipient's own generation and nothing of other recipients", c do
      other = ei_recipient_fixture(c.admin)
      assert {:ok, %{recipient: %{id: id}}} = EiReads.catalog(params(c, credential(other)))
      assert id == other.recipient_id
    end
  end

  describe "the catalog of one application" do
    test "lists the views it exports, their fields as EI receives them, and those it does not",
         c do
      environment = production()
      application = submitted(c, "reads-")
      unknown_exit = EiExportFixtures.field("note", EiExportFixtures.leaf("string", "string"))

      entries =
        Map.update!(
          EiExportFixtures.entries(),
          "fields",
          &(&1 ++ [%{unknown_exit | "exit" => "hashed"}])
        )

      opened =
        EiExportFixtures.field(
          "opened_on",
          EiExportFixtures.leaf("string", "date", %{"format" => "date"})
        )

      dated =
        EiExportFixtures.accounts()
        |> Map.merge(%{"date" => "opened_on", "medium" => "transcript"})
        |> Map.update!("fields", &(&1 ++ [opened]))

      document =
        EiExportFixtures.export_document(%{
          "application" => application.name,
          "views" => [entries, dated, EiExportFixtures.audit_log()]
        })

      in_force =
        deployed(c, application, environment, ei_export_document_id: kept(application, document))

      asked = %{"environment" => environment.name, "application" => application.name}

      assert {:ok, %{answer: answer}} = EiReads.catalog(Map.merge(params(c), asked))

      assert {:ok, _valid} =
               answer
               |> Jason.encode!()
               |> Jason.decode!()
               |> JSV.validate(described("ApplicationExport"))

      assert Map.delete(answer, :views) == %{
               environment: environment.name,
               application: application.name,
               deployment: in_force.id,
               version: "sha256:abababababab",
               notExported: [
                 %{name: "audit_log", reason: "refused"},
                 %{name: "entries.note", reason: "dropped"}
               ]
             }

      assert [%{name: "entries", fields: fields} = shown_entries, %{name: "accounts"} = accounts] =
               answer.views

      assert Map.delete(shown_entries, :fields) == %{
               name: "entries",
               label: "Entries",
               key: ["entry_id"],
               format: "0123456789ab",
               document: false,
               title: nil,
               date: nil,
               medium: nil
             }

      assert Map.take(accounts, [:document, :title, :date, :medium]) ==
               %{document: true, title: "name", date: "opened_on", medium: "transcript"}

      assert Enum.map(fields, & &1.name) == ["entry_id", "member_id", "account_id", "lines"]

      assert Enum.find(fields, &(&1.name == "entry_id")).schema ==
               EiExportFixtures.leaf("integer", "integer")

      assert Enum.find(fields, &(&1.name == "member_id")) == %{
               name: "member_id",
               label: "Member_id",
               exit: "pseudonym",
               schema: %{
                 "type" => "string",
                 "pattern" => "^p[1-9][0-9]*_[A-Za-z0-9_-]{22}$",
                 "x-ehos-contract-type" => "id",
                 "x-ehos-contract-refers-to" => "member",
                 "x-ehos-pseudonym" => "member"
               }
             }

      assert [%Event{application_id: application_id, environment_id: environment_id}] =
               rows(:allowed)

      assert {application_id, environment_id} ==
               {application.version.application_id, environment.id}
    end

    test "gives a pseudonymised leaf inside a list, nullable, the pseudonym's form", c do
      environment = production()
      application = submitted(c)

      member =
        EiExportFixtures.leaf(["integer", "null"], "id", %{
          "minimum" => 1,
          "x-ehos-pseudonym" => "member",
          "x-ehos-contract-refers-to" => "member"
        })

      members =
        EiExportFixtures.field("members", %{"type" => "array", "items" => member}, "pseudonym")

      view =
        EiExportFixtures.view(
          "members",
          [
            EiExportFixtures.field("entry_id", EiExportFixtures.leaf("integer", "integer")),
            members
          ],
          ["entry_id"]
        )

      document =
        EiExportFixtures.export_document(%{"application" => application.name, "views" => [view]})

      deployed(c, application, environment, ei_export_document_id: kept(application, document))
      asked = %{"environment" => environment.name, "application" => application.name}

      assert {:ok, %{answer: %{views: [%{fields: [_entry_id, field]}]}}} =
               EiReads.catalog(Map.merge(params(c), asked))

      assert field.schema == %{
               "type" => "array",
               "items" => %{
                 "type" => ["string", "null"],
                 "pattern" => "^p[1-9][0-9]*_[A-Za-z0-9_-]{22}$",
                 "x-ehos-contract-type" => "id",
                 "x-ehos-contract-refers-to" => "member",
                 "x-ehos-pseudonym" => "member"
               }
             }
    end

    test "is refused, recorded, for an export paused or absent, elsewhere, or of a service", c do
      [paused, none, exporting] = for _ <- 1..3, do: production()
      ephemeral = environment_fixture()
      application = submitted(c)
      service = submitted(c, "service")
      document = EiExportFixtures.export_document(%{"application" => application.name})
      id = kept(application, document)
      deployed(c, application, paused, ei_export_refusal: ["export document: refused"])
      deployed(c, application, none)
      deployed(c, application, ephemeral, ei_export_document_id: id)
      service_document = EiExportFixtures.export_document(%{"application" => service.name})
      deployed(c, service, exporting, ei_export_document_id: kept(service, service_document))
      as_service(service)

      for {environment, name} <- [
            {paused, application.name},
            {none, application.name},
            {ephemeral, application.name},
            {exporting, service.name}
          ] do
        asked = %{"environment" => environment.name, "application" => name}
        assert EiReads.catalog(Map.merge(params(c), asked)) == {:error, :not_exported}
      end

      assert length(rows(:refused)) == 4
      assert {:ok, %{answer: catalog}} = EiReads.catalog(params(c))
      refute Enum.any?(catalog.applications, &(&1.name == service.name))
    end
  end

  describe "what one application lets out" do
    test "is what the list has of it, with each value that leaves", c do
      office = submitted(c)
      in_office = deployed(c, office, production(), exporting(office))
      _in_ledger = deployed(c, submitted(c), production(), [])

      assert {:ok, export, views} = EiReads.export(c.admin, in_office.id)
      assert {:ok, exports} = EiReads.exports(c.admin)
      assert export == Enum.find(exports, &(&1.deployment == in_office.id))
      assert Enum.map(views, & &1.view) == Enum.map(export.views, & &1.name)

      assert Enum.map(views, fn view -> view.fields |> Enum.map(& &1.field) |> Enum.uniq() end) ==
               Enum.map(export.views, & &1.fields)
    end

    test "is not given of a deployment that is not in force in production", c do
      office = submitted(c)
      elsewhere = deployed(c, office, environment_fixture(), exporting(office))

      for id <- [elsewhere.id, Ecto.UUID.generate(), "no id"] do
        assert EiReads.export(c.admin, id) == {:error, :not_found}, id
      end
    end

    test "is refused, and recorded, to a person who does not manage recipients", c do
      office = submitted(c)
      in_office = deployed(c, office, production(), exporting(office))
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      for scope <- [Scope.for_person(operator), nil] do
        assert EiReads.export(scope, in_office.id) == {:error, :forbidden}
      end

      assert %Event{outcome: :refused, reason: "missing_capability"} =
               Repo.get_by!(Event, action: "ei_export.read", actor_id: operator.id)
    end
  end

  # The statements of docs/audit-api.md, "Before you add new keys for the recipients".
  describe "the guide to what leaves" do
    test "deletes the export documents that nothing names, and no other", c do
      [ledger, office, visits] = for _ <- 1..3, do: submitted(c)
      deployment = deployed(c, ledger, environment_fixture(), exporting(ledger))
      build = built(c, visits, exporting(visits))
      [ei_export_document_id: _planted] = exporting(office)

      assert %{num_rows: 1} = Repo.query!(guided(:delete))

      assert Enum.sort(Repo.all(from d in ExportDocument, select: d.id)) ==
               Enum.sort([deployment.ei_export_document_id, build.ei_export_document_id])
    end

    test "lists the deployments that the role reads from, in each state in force", c do
      environment = production()
      [ledger, office, service] = for _ <- 1..3, do: submitted(c)
      old = c |> deployed(ledger, environment, exporting(ledger)) |> hours_ago(2)
      new = deployed(c, ledger, environment, exporting(ledger))
      no_export = deployed(c, office, environment)
      _ephemeral = deployed(c, office, environment_fixture(), exporting(office))
      _service = deployed(c, service, environment, exporting(service))
      as_service(service)

      for state <- Deployment.in_force() do
        Repo.update_all(where(Deployment, id: ^new.id), set: [state: state])

        assert by_the_guide() == by_ehos()

        assert by_the_guide() ==
                 Enum.sort([{new.id, new.ei_export_document_id}, {no_export.id, nil}])
      end

      # Whoever has the database's password can so put an older deployment in force.
      Repo.update_all(where(Deployment, id: ^new.id), set: [state: :failed])
      assert {old.id, old.ei_export_document_id} in by_the_guide()
      assert by_the_guide() == by_ehos()

      Repo.update_all(where(Environment, id: ^environment.id),
        set: [removed_at: DateTime.utc_now()]
      )

      assert {by_the_guide(), by_ehos()} == {[], []}
    end
  end

  describe "a read of a view's rows" do
    test "grants the view's entry, the address and a credential for its export alone", c do
      environment = production()
      application = submitted(c, "reads-")
      document = EiExportFixtures.export_document(%{"application" => application.name})

      in_force =
        deployed(c, application, environment, ei_export_document_id: kept(application, document))

      since = "2026-12-22T09:10:00.123456Z"

      assert {:ok, grant} =
               EiReads.read(
                 read_params(c, environment, application, "entries", %{"since" => since})
               )

      {:ok, %{entry: entry}} = EiExport.Document.entry(document, "entries")

      assert Map.drop(grant, [:read, :credential, :jti]) == %{
               recipient: %{
                 id: c.key_file.recipient_id,
                 name: c.key_file.recipient_name,
                 pseudonymGeneration: 1
               },
               address: Deployments.web_address(application.name, environment.name),
               entry: entry,
               dropped: [],
               format: "0123456789ab",
               generation: 1,
               titles: %{}
             }

      audience = "#{application.name}/#{environment.name}"
      assert {:ok, claims} = Credentials.verify(grant.credential, audience)
      client_id = "recipient:" <> c.key_file.recipient_id

      assert Map.take(claims, ~w(sub aud cap scp act client_id ehos_subject_kind jti)) == %{
               "sub" => c.key_file.recipient_id,
               "aud" => audience,
               "cap" => ["ehos_export"],
               "scp" => %{"ehos_export" => %{"view" => ["entries"]}},
               "act" => %{"sub" => "ei"},
               "client_id" => client_id,
               "ehos_subject_kind" => "recipient",
               "jti" => grant.jti
             }

      assert claims["exp"] - claims["iat"] == 60

      assert [%Event{id: id, details: details} = row] = rows(:allowed)

      assert {id, row.application_id, row.environment_id} ==
               {grant.read, application.version.application_id, environment.id}

      assert Map.drop(details, ["pinned"]) == %{
               "kind" => "rows",
               "environment" => environment.name,
               "application" => application.name,
               "view" => "entries",
               "first" => true,
               "since" => since,
               "jti" => grant.jti,
               "deployment" => in_force.id
             }
    end

    test "names the fields EHOS cannot read, and the entry without them", c do
      environment = production()
      application = submitted(c)
      unknown_exit = EiExportFixtures.field("note", EiExportFixtures.leaf("string", "string"))

      entries =
        Map.update!(
          EiExportFixtures.entries(),
          "fields",
          &(&1 ++ [%{unknown_exit | "exit" => "hashed"}])
        )

      document =
        EiExportFixtures.export_document(%{
          "application" => application.name,
          "views" => [entries]
        })

      deployed(c, application, environment, ei_export_document_id: kept(application, document))
      asked = read_params(c, environment, application, "entries", %{"first" => false})

      assert {:ok, %{dropped: ["note"], entry: entry}} = EiReads.read(asked)
      refute Enum.any?(entry["fields"], &(&1["name"] == "note"))
      assert [%Event{details: %{"first" => false} = details}] = rows(:allowed)
      refute Map.has_key?(details, "since")
    end

    test "is refused, recorded, for a view not exported, an export paused, or elsewhere", c do
      [exporting, paused] = for _ <- 1..2, do: production()
      ephemeral = environment_fixture()
      application = submitted(c)
      document = EiExportFixtures.export_document(%{"application" => application.name})
      id = kept(application, document)
      deployed(c, application, exporting, ei_export_document_id: id)
      deployed(c, application, paused, ei_export_refusal: ["export document: refused"])
      deployed(c, application, ephemeral, ei_export_document_id: id)

      for {environment, view} <- [
            {exporting, "audit_log"},
            {exporting, "no_such_view"},
            {paused, "entries"},
            {ephemeral, "entries"}
          ] do
        assert EiReads.read(read_params(c, environment, application, view)) ==
                 {:error, :not_exported}
      end

      assert [%Event{reason: "not_exported", details: details} | _] = rows(:refused)
      assert {details["kind"], details["view"]} == {"rows", "audit_log"}
      assert length(rows(:refused)) == 4
    end

    test "that is malformed is refused before its credential is read, and not recorded", c do
      environment = production()
      application = submitted(c)
      asked = read_params(c, environment, application, "entries")

      for malformed <- [
            Map.merge(asked, %{"first" => false, "since" => "2026-12-22T09:10:00Z"}),
            Map.put(asked, "kind", "catalog"),
            Map.merge(asked, %{"kind" => "documents", "since" => "2026-12-22T09:10:00Z"}),
            Map.delete(asked, "view"),
            Map.put(asked, "first", "true"),
            Map.put(asked, "since", 1)
          ] do
        assert EiReads.read(malformed) == {:error, :invalid_request}
      end

      assert rows(:refused) == []
    end
  end

  describe "a read of a document view's documents" do
    test "grants the titles its references can show, and a credential for those views' export too",
         c do
      environment = production()
      application = submitted(c, "documents-")
      entries = %{EiExportFixtures.entries() | "document" => true}

      document =
        EiExportFixtures.export_document(%{
          "application" => application.name,
          "views" => [entries, EiExportFixtures.accounts()]
        })

      in_force =
        deployed(c, application, environment, ei_export_document_id: kept(application, document))

      asked = read_params(c, environment, application, "entries", %{"kind" => "documents"})
      assert {:ok, grant} = EiReads.read(asked)

      # The member's id leaves as a pseudonym: no title is named for a person.
      assert grant.titles == %{
               "account" => EiExportFixtures.leaf("string", "string", %{"maxLength" => 200})
             }

      assert {:ok, claims} =
               Credentials.verify(grant.credential, "#{application.name}/#{environment.name}")

      assert claims["scp"] == %{"ehos_export" => %{"view" => ["entries", "accounts"]}}

      assert [%Event{details: details}] = rows(:allowed)

      assert Map.drop(details, ["pinned", "jti"]) == %{
               "kind" => "documents",
               "environment" => environment.name,
               "application" => application.name,
               "view" => "entries",
               "first" => true,
               "titles" => ["accounts"],
               "deployment" => in_force.id
             }
    end

    test "a document view whose references show no title reaches its own export alone", c do
      environment = production()
      application = submitted(c, "documents-")
      document = EiExportFixtures.export_document(%{"application" => application.name})
      deployed(c, application, environment, ei_export_document_id: kept(application, document))

      asked = read_params(c, environment, application, "accounts", %{"kind" => "documents"})
      assert {:ok, %{titles: titles, credential: credential}} = EiReads.read(asked)
      assert titles == %{}

      assert {:ok, %{"scp" => %{"ehos_export" => %{"view" => ["accounts"]}}}} =
               Credentials.verify(credential, "#{application.name}/#{environment.name}")

      assert [%Event{details: details}] = rows(:allowed)
      refute Map.has_key?(details, "titles")
    end

    test "is refused, recorded, for a view that is not a document view", c do
      environment = production()
      application = submitted(c, "documents-")
      document = EiExportFixtures.export_document(%{"application" => application.name})
      deployed(c, application, environment, ei_export_document_id: kept(application, document))

      asked = read_params(c, environment, application, "entries", %{"kind" => "documents"})
      assert EiReads.read(asked) == {:error, :not_a_document}

      assert [%Event{reason: "not_a_document", details: %{"kind" => "documents"}}] =
               rows(:refused)

      # A view that is not exported is not_exported first, whatever is asked of it.
      refused = read_params(c, environment, application, "audit_log", %{"kind" => "documents"})
      assert EiReads.read(refused) == {:error, :not_exported}
    end
  end

  describe "the system credential of a read" do
    test "lives 60 seconds, never past the recipient's credential, and none past its end" do
      recipient = %{id: Ecto.UUID.generate()}
      now = System.os_time(:second)

      assert {:ok, %{lifetime: 60}} =
               Credentials.issue_for_recipient_read(
                 recipient,
                 {"ledger", "production"},
                 ["entries"],
                 now + 600
               )

      assert {:ok, %{lifetime: lifetime}} =
               Credentials.issue_for_recipient_read(
                 recipient,
                 {"ledger", "production"},
                 ["entries"],
                 now + 30
               )

      assert lifetime in 29..30

      assert Credentials.issue_for_recipient_read(
               recipient,
               {"ledger", "production"},
               ["entries"],
               now - 1
             ) ==
               {:error, :expired}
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

    test "that the role offers is taken by an administrator's act, with a generation more for each recipient",
         c do
      second = ei_recipient_fixture(c.admin)
      removed = ei_recipient_fixture(c.admin)
      {:ok, _} = EiRecipients.remove(c.admin, removed.recipient_id)
      {:ok, _read} = EiReads.catalog(params(c))
      {:error, :pseudonym_key_changed} = EiReads.catalog(offering(c, @other))

      assert {:ok,
              %{
                pinned: @fingerprint,
                offered: @other,
                offered_at: %DateTime{},
                acceptable?: true
              }} =
               EiReads.pseudonym_key(c.admin)

      assert {:ok, %{pinned: @other, offered: nil, offered_at: nil, acceptable?: false}} =
               EiReads.renew_pseudonym_key(c.admin, @other)

      # A second person who saw the same notice changes nothing.
      assert EiReads.renew_pseudonym_key(c.admin, @other) == {:error, :key_not_offered}

      assert {:ok, %{recipient: %{pseudonymGeneration: 2}}} = EiReads.catalog(offering(c, @other))
      assert {:ok, listed} = EiRecipients.list(c.admin)

      assert Map.new(listed, &{&1.id, &1.pseudonym_generation}) == %{
               c.key_file.recipient_id => 2,
               second.recipient_id => 2
             }

      assert Repo.get!(Recipient, removed.recipient_id).pseudonym_generation == 1

      assert [
               %Event{outcome: :allowed, actor_id: actor, details: details},
               %Event{outcome: :refused}
             ] =
               renewals()

      assert actor == c.administrator.id

      assert details == %{
               "fingerprint" => @other,
               "replaced" => @fingerprint,
               "recipients" => 2
             }
    end

    test "that was replaced is refused, and a pod that still runs with it pins nothing", c do
      renewed(c)

      for _ <- 1..2,
          do: assert(EiReads.catalog(params(c)) == {:error, :pseudonym_key_changed})

      assert EiReads.pinned_fingerprint() == @other

      # Nor does the administrator who sees that pod's key.
      assert {:ok, %{offered: @fingerprint, acceptable?: false}} = EiReads.pseudonym_key(c.admin)

      assert EiReads.renew_pseudonym_key(c.admin, @fingerprint) == {:error, :key_not_offered}
      assert {:ok, %{recipient: %{pseudonymGeneration: 2}}} = EiReads.catalog(offering(c, @other))
    end

    test "is the last one taken, whatever the clock said", c do
      Repo.insert!(%PseudonymFingerprint{
        fingerprint: @fingerprint,
        inserted_at: DateTime.add(DateTime.utc_now(), 1, :hour)
      })

      {:error, :pseudonym_key_changed} = EiReads.catalog(offering(c, @other))
      assert {:ok, %{pinned: @other}} = EiReads.renew_pseudonym_key(c.admin, @other)
      assert {:ok, _read} = EiReads.catalog(offering(c, @other))
    end

    test "that a read was refused for is shown until a read is allowed again", c do
      assert EiReads.pseudonym_key(c.admin) ==
               {:ok,
                %{pinned: nil, pinned_at: nil, offered: nil, offered_at: nil, acceptable?: false}}

      {:ok, _read} = EiReads.catalog(params(c))
      {:error, :pseudonym_key_changed} = EiReads.catalog(offering(c, @other))
      assert {:ok, %{offered: @other}} = EiReads.pseudonym_key(c.admin)

      # The old key is back: there is nothing to accept.
      {:ok, _read} = EiReads.catalog(params(c))
      assert {:ok, %{pinned: @fingerprint, offered: nil}} = EiReads.pseudonym_key(c.admin)
      assert EiReads.renew_pseudonym_key(c.admin, @other) == {:error, :key_not_offered}
    end

    test "that was put back is seen at the next read of any recipient, whatever that read answers",
         c do
      second = ei_recipient_fixture(c.admin)
      theirs = %{c | key_file: second, credential: credential(second)}
      {:ok, _read} = EiReads.catalog(params(c))

      # A read past the key check was with the pinned key, though it exported nothing.
      {:error, :pseudonym_key_changed} = EiReads.catalog(offering(c, @other))
      asked = %{"environment" => "nowhere", "application" => "nothing"}
      assert EiReads.catalog(Map.merge(params(theirs), asked)) == {:error, :not_exported}
      assert {:ok, %{offered: nil}} = EiReads.pseudonym_key(c.admin)

      # The newest read counts, whoever's it is, and one refused before the check says nothing.
      {:ok, _read} = EiReads.catalog(params(c))
      {:error, :pseudonym_key_changed} = EiReads.catalog(offering(theirs, @other))
      stub_hits(%{"ei_reads:#{c.key_file.recipient_id}" => {:deny, 1_000}})
      assert {:error, {:rate_limited, _seconds}} = EiReads.catalog(params(c))
      assert {:ok, %{offered: @other}} = EiReads.pseudonym_key(c.admin)

      # A recipient that was removed reads no more, so its last read says nothing of now.
      {:ok, _removed} = EiRecipients.remove(c.admin, second.recipient_id)
      assert {:ok, %{offered: nil}} = EiReads.pseudonym_key(c.admin)
    end

    test "that a read was refused for is still shown after a read with a removed key of its recipient",
         c do
      {:ok, _read} = EiReads.catalog(params(c))
      {:error, :pseudonym_key_changed} = EiReads.catalog(offering(c, @other))
      _second = ei_key_fixture(c.admin, c.key_file)
      kid = c.key_file.private_jwk["kid"]
      {:ok, _removed} = EiRecipients.remove_key(c.admin, c.key_file.recipient_id, kid)

      # Refused before the check of the role's key, so it says nothing of that key.
      assert EiReads.catalog(params(c)) == {:error, :invalid_token}

      assert ["revoked", "pseudonym_key_changed"] =
               :refused |> rows() |> Enum.map(& &1.reason) |> Enum.sort(:desc)

      assert {:ok, %{offered: @other, acceptable?: true}} = EiReads.pseudonym_key(c.admin)
    end

    test "is taken only as the role offers it, and only by whoever manages the recipients", c do
      # Before the first read, the role's first key is the one pinned.
      assert EiReads.renew_pseudonym_key(c.admin, @other) == {:error, :key_not_offered}
      {:ok, _read} = EiReads.catalog(params(c))
      {:error, :pseudonym_key_changed} = EiReads.catalog(offering(c, @other))

      for fingerprint <- [@fingerprint, String.duplicate("c3", 32), String.upcase(@other), nil, 7] do
        assert EiReads.renew_pseudonym_key(c.admin, fingerprint) == {:error, :key_not_offered},
               inspect(fingerprint)
      end

      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      for scope <- [Scope.for_person(operator), nil] do
        assert EiReads.pseudonym_key(scope) == {:error, :forbidden}
        assert EiReads.renew_pseudonym_key(scope, @other) == {:error, :forbidden}
      end

      assert EiReads.pinned_fingerprint() == @fingerprint
      assert {:ok, [%{pseudonym_generation: 1}]} = EiRecipients.list(c.admin)
      assert "missing_capability" in Enum.map(renewals(), & &1.reason)
    end

    # The recipient is read before the decision, and the key and the generation in it, together: a
    # renewal between the two gives the read both of its sides.
    test "renewed after a read verified its recipient gives that read the new generation", c do
      {:ok, _read} = EiReads.catalog(params(c))
      {:error, :pseudonym_key_changed} = EiReads.catalog(offering(c, @other))

      stub(Ehos.RateLimitMock, :hit, fn _key, _window, _limit, _count ->
        Repo.insert!(%PseudonymFingerprint{fingerprint: @other})
        _recipients = EiRecipients.raise_generations()
        {:allow, 1}
      end)

      assert {:ok, %{recipient: %{pseudonymGeneration: 2}}} = EiReads.catalog(offering(c, @other))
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
      _second = ei_key_fixture(c.admin, c.key_file)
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

  describe "the domain feed" do
    setup c do
      feed = feed(c.administrator)
      first = activated(feed, [graph(feed, "Bookkeeping")])
      assert Ehos.DomainFeed.render_next() == {:rendered, :item}
      exports(feed, first.deployment_id)

      named =
        Map.merge(params(c), %{
          "environment" => feed.environment,
          "application" => feed.application
        })

      %{feed: feed, first: first, item: item(feed, first), named: named}
    end

    test "is read page by page, and each read recorded with what it asked", c do
      asked = Map.merge(c.named, %{"after" => nil, "limit" => 10})

      assert {:ok, %{answer: %{items: [%{item: item}], next: item}}} = EiReads.feed(asked)
      assert item == c.item

      assert {:ok, %{answer: %{items: [], next: ^item}}} =
               EiReads.feed(%{asked | "after" => item})

      assert Enum.map(rows(:allowed), & &1.details) == [
               %{
                 "kind" => "feed",
                 "environment" => c.feed.environment,
                 "application" => c.feed.application,
                 "after" => nil,
                 "limit" => 10,
                 "pinned" => @fingerprint
               },
               %{
                 "kind" => "feed",
                 "environment" => c.feed.environment,
                 "application" => c.feed.application,
                 "after" => item,
                 "limit" => 10
               }
             ]
    end

    test "names its newest item in the catalog, and its whole description is read", c do
      assert {:ok, %{answer: catalog}} = EiReads.catalog(params(c))
      [application] = Enum.filter(catalog.applications, &(&1.name == c.feed.application))
      assert [%{domain: %{currentItem: item}}] = application.environments
      assert item == c.item

      assert {:ok, %{answer: %{item: ^item}}} = EiReads.current(c.named)
      assert [_catalog, %Event{details: %{"kind" => "current"}}] = rows(:allowed)
    end

    test "names its newest item in the catalog while a new deployment rolls out", c do
      rolling_out = deployment(c.feed, [graph(c.feed, "Accounts")], :pending)
      exports(c.feed, rolling_out.id)

      assert {:ok, %{answer: catalog}} = EiReads.catalog(params(c))
      [application] = Enum.filter(catalog.applications, &(&1.name == c.feed.application))
      assert [%{domain: %{currentItem: item}}] = application.environments
      assert item == c.item
    end

    # The description of the business leaves with the first view that leaves, and stops with the
    # last one, so a request for one that does not leave renders nothing either.
    test "leaves only while the deployment in force exports a view", c do
      stub(RenderMock, :digest, fn -> "sha256:" <> String.duplicate("f", 64) end)
      test = self()

      stub(RenderMock, :document, fn documents, budget ->
        send(test, :rendered)
        RenderImpl.document(documents, budget)
      end)

      asked = Map.merge(c.named, %{"after" => nil, "limit" => 10})

      for export <- [:none, :refused] do
        exports(c.feed, c.first.deployment_id, export)

        assert EiReads.feed(asked) == {:error, :not_exported}

        assert EiReads.current(c.named, domain_feed: [render: RenderMock]) ==
                 {:error, :not_exported}
      end

      refute_received :rendered

      assert Enum.map(rows(:refused), &{&1.details["kind"], &1.reason}) ==
               for(_export <- 1..2, kind <- ["feed", "current"], do: {kind, "not_exported"})
    end

    # The deployment before still runs, and still exports, while the one that stops the export rolls
    # out: the newest one in force decides, for the views as for the description.
    test "stops, with the views, once a newer deployment that exports nothing is in force", c do
      newer = deployment(c.feed, [], :pending)
      whole = Map.merge(c.named, %{"after" => nil, "limit" => 10})
      page = read_params(c, %{name: c.feed.environment}, %{name: c.feed.application}, "entries")

      for {export, shown} <- [{:none, []}, {:refused, ["paused"]}] do
        exports(c.feed, newer.id, export)

        assert EiReads.feed(whole) == {:error, :not_exported}
        assert EiReads.current(c.named) == {:error, :not_exported}
        assert EiReads.read(page) == {:error, :not_exported}
        assert EiReads.catalog(c.named) == {:error, :not_exported}

        assert {:ok, %{answer: catalog}} = EiReads.catalog(params(c))

        assert for(
                 application <- catalog.applications,
                 application.name == c.feed.application,
                 environment <- application.environments,
                 do: environment.export.state
               ) == shown
      end

      # A rollout that fails leaves the deployment before it in force, and its export with it.
      Repo.update!(Ecto.Changeset.change(newer, state: :failed))
      assert {:ok, %{answer: %{items: [%{item: item}]}}} = EiReads.feed(whole)
      assert item == c.item
      assert {:ok, _granted} = EiReads.read(page)
    end

    test "is named in the catalog only while the export is not paused", c do
      exports(c.feed, c.first.deployment_id, :refused)

      assert {:ok, %{answer: catalog}} = EiReads.catalog(params(c))
      [application] = Enum.filter(catalog.applications, &(&1.name == c.feed.application))
      assert [%{export: %{state: "paused"}, domain: nil}] = application.environments
    end

    # The first export opens the whole feed: what the application's business was before it too.
    test "gives the items of deployments from before the first export too", c do
      exports(c.feed, c.first.deployment_id, :none)
      second = activated(c.feed, [graph(c.feed, "Accounts")])
      assert Ehos.DomainFeed.render_next() == {:rendered, :item}
      exports(c.feed, second.deployment_id)

      asked = Map.merge(c.named, %{"after" => nil, "limit" => 10})
      assert {:ok, %{answer: %{items: items}}} = EiReads.feed(asked)
      assert Enum.map(items, & &1.item) == [c.item, item(c.feed, second)]
    end

    # The role's pool has 3 connections, each dropped past 4 seconds; a render takes up to 30.
    test "waits for the whole description's render before its decision holds a connection", c do
      stub(RenderMock, :digest, fn -> "sha256:" <> String.duplicate("e", 64) end)
      test = self()

      expect(RenderMock, :document, 1, fn documents, budget ->
        send(test, {:rendering, self()})

        receive do
          :go -> RenderImpl.document(documents, budget)
        end
      end)

      reader = Task.async(fn -> EiReads.current(c.named, domain_feed: [render: RenderMock]) end)
      assert_receive {:rendering, render}, 5_000
      query = Task.async(fn -> Repo.query!("SELECT 1") end)
      answered = Task.yield(query, 1_000)
      send(render, :go)

      assert {:ok, %{rows: [[1]]}} = answered
      assert {:ok, %{answer: %{item: item}}} = Task.await(reader, 10_000)
      assert item == c.item
    end

    # A limit is taken before the slow work it guards, and a render can take up to 30 seconds.
    test "renders nothing for a read past the recipient's bound, or with a key not pinned", c do
      stub(RenderMock, :digest, fn -> "sha256:" <> String.duplicate("d", 64) end)
      test = self()

      stub(RenderMock, :document, fn documents, budget ->
        send(test, :rendered)
        RenderImpl.document(documents, budget)
      end)

      key = "ei_reads:" <> c.key_file.recipient_id
      stub_hits(%{key => {:deny, 1_500}})

      assert EiReads.current(c.named, domain_feed: [render: RenderMock]) ==
               {:error, {:rate_limited, 2}}

      stub_hits()
      assert {:ok, _read} = EiReads.catalog(params(c))
      other = Map.put(c.named, "keyFingerprint", String.duplicate("b2", 32))

      assert EiReads.current(other, domain_feed: [render: RenderMock]) ==
               {:error, :pseudonym_key_changed}

      refute_received :rendered
    end

    test "answers unavailable when the render fails, and renders it once", c do
      stub(RenderMock, :digest, fn -> "sha256:" <> String.duplicate("c", 64) end)
      test = self()

      stub(RenderMock, :document, fn _documents, _budget ->
        send(test, :rendered)
        raise ArgumentError, "the renderer failed"
      end)

      capture_log(fn ->
        assert EiReads.current(c.named, domain_feed: [render: RenderMock]) ==
                 {:error, :unavailable}
      end)

      assert_received :rendered
      refute_received :rendered
    end

    test "refuses a request it does not read, and an application not in production", c do
      assert EiReads.feed(Map.merge(c.named, %{"after" => nil, "limit" => 0})) ==
               {:error, :invalid_request}

      assert EiReads.feed(Map.merge(c.named, %{"after" => "a/b", "limit" => 10})) ==
               {:error, :invalid_request}

      assert EiReads.current(Map.put(c.named, "limit", 10)) == {:error, :invalid_request}
      assert EiReads.current(%{c.named | "environment" => "staging"}) == {:error, :not_exported}

      assert EiReads.feed(Map.merge(c.named, %{"after" => "#{c.item}0", "limit" => 10})) ==
               {:error, :invalid_request}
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

  defp read_params(c, environment, application, view, more \\ %{}),
    do:
      c
      |> params()
      |> Map.merge(%{
        "kind" => "rows",
        "environment" => environment.name,
        "application" => application.name,
        "view" => view,
        "first" => true
      })
      |> Map.merge(more)

  # A schema of the role's API description, as the role answers it.
  defp described(name) do
    document = "priv/openapi/ehos.ei/v1.json" |> File.read!() |> Jason.decode!()

    %{"$defs" => document["components"]["schemas"], "$ref" => "#/$defs/" <> name}
    |> Jason.encode!()
    |> String.replace("#/components/schemas/", "#/$defs/")
    |> Jason.decode!()
    |> Ehos.JsonSchema.ecma()
    |> JSV.build!(formats: true)
  end

  defp guided(statement) do
    guide = File.read!("docs/audit-api.md")

    [_report, [_, list], [_, delete]] = Regex.scan(~r/```sql\n(.*?)```/s, guide)
    %{delete: delete, list: list}[statement]
  end

  defp by_the_guide do
    %{columns: columns, rows: rows} = Repo.query!(guided(:list))

    rows
    |> Enum.map(fn row ->
      row = columns |> Enum.zip(row) |> Map.new()
      if row["export"], do: assert(%{"views" => [_ | _]} = row["document"])
      {Ecto.UUID.load!(row["deployment"]), row["export"] && Ecto.UUID.load!(row["export"])}
    end)
    |> Enum.sort()
  end

  defp by_ehos,
    do:
      Deployments.in_force_in_production()
      |> Enum.map(&{&1.deployment, &1.ei_export_document_id})
      |> Enum.sort()

  defp hours_ago(deployment, hours) do
    at = DateTime.add(deployment.inserted_at, -hours, :hour)
    Repo.update_all(where(Deployment, id: ^deployment.id), set: [inserted_at: at])
    %{deployment | inserted_at: at}
  end

  defp kept(application, document) do
    {:ok, kept} = EiExport.read(EiExportFixtures.export_bytes(document), application.name)
    EiExport.keep(application.version.application_id, kept)
  end

  # What a deployment of `application` keeps when it brought an export document of 2 views.
  defp exporting(application) do
    document = EiExportFixtures.export_document(%{"application" => application.name})
    [ei_export_document_id: kept(application, document)]
  end

  defp as_service(application),
    do:
      Repo.update_all(
        from(a in Application, where: a.id == ^application.version.application_id),
        set: [kind: :service]
      )

  defp params(c, token \\ nil),
    do: %{"subjectToken" => token || c.credential, "keyFingerprint" => @fingerprint}

  defp offering(c, fingerprint), do: Map.put(params(c), "keyFingerprint", fingerprint)

  # A role that read with `@fingerprint`, then came back with `@other`, which was accepted.
  defp renewed(c) do
    {:ok, _read} = EiReads.catalog(params(c))
    {:error, :pseudonym_key_changed} = EiReads.catalog(offering(c, @other))
    {:ok, _key} = EiReads.renew_pseudonym_key(c.admin, @other)
  end

  defp renewals,
    do:
      Repo.all(
        from e in Event,
          where: e.action == "ei_pseudonym_key.renew",
          order_by: [e.occurred_at, e.id]
      )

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

  defp built(c, application, export) do
    Repo.insert!(%Build{
      application_id: application.version.application_id,
      image: "registry.example/#{application.name}@" <> @digest,
      image_digest: @digest,
      manifest: "{}",
      manifest_digest: application.version.digest,
      bundle_digest: String.duplicate("e", 64),
      ei_export_document_id: export[:ei_export_document_id],
      registered_by_id: c.administrator.id
    })
  end

  # An environment of the catalog whose deployment in force is `deployment`, which exports.
  defp shown(environment, deployment),
    do: %{
      name: environment.name,
      deployment: deployment.id,
      version: "sha256:abababababab",
      export: %{state: "exported", reasons: []},
      views: 2,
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
