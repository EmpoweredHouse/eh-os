defmodule Ehos.EiExport.DocumentTest do
  # D-EI: how EHOS reads an export document, and what of it the role is given. What the reader
  # holds a field's schema to is `Ehos.EiExport.FieldSchemaTest`'s.
  use ExUnit.Case, async: true

  import Ehos.EiExportFixtures

  alias Ehos.EiExport.Document
  alias Ehos.Reductions

  @moduletag evidence: "D-EI"

  doctest Document

  defp read(document), do: document |> export_bytes() |> Document.read("ledger")

  # The document view `accounts`, dated by `field`, which is added to it.
  defp dated(field) do
    with_view(1, fn view ->
      %{view | "date" => field["name"], "fields" => view["fields"] ++ [field]}
    end)
  end

  defp with_view(index, fun),
    do: update_in(export_document(), ["views", Access.at(index)], fun)

  defp with_field(view, index, fun),
    do: with_view(view, &update_in(&1, ["fields", Access.at(index)], fun))

  test "keeps a valid document as given, named by the digest of its canonical form" do
    document = export_document()

    assert {:ok, %{document: ^document, digest: "sha256:" <> hex}} = read(document)
    assert String.length(hex) == 64
  end

  # An application's name may hold a hyphen, as ehos.yaml's does, and its contracts' names with it.
  test "keeps a document of an application whose name holds a hyphen" do
    document =
      export_document(%{
        "application" => "ledger-book",
        "views" => [Map.put(entries(), "contract", "ledger-book.entries")]
      })

    assert {:ok, %{document: ^document}} =
             document |> export_bytes() |> Document.read("ledger-book")
  end

  test "keeps the format as the document gives it" do
    document = with_view(0, &Map.put(&1, "format", "fedcba987654"))

    assert {:ok, %{document: %{"views" => [%{"format" => "fedcba987654"} | _]}}} = read(document)
  end

  test "keeps a field whose exit it does not know, and gives the role the view without it" do
    unknown = field("hint", %{"oneOf" => []}, "sealed")
    document = with_view(0, &update_in(&1, ["fields"], fn fields -> fields ++ [unknown] end))

    assert {:ok, %{document: ^document}} = read(document)

    assert Document.entry(document, "entries") ==
             {:ok, %{entry: entries(), dropped: ["hint"]}}
  end

  # The role names each field it leaves out, so such a field has a name all the same.
  test "refuses a field whose exit it does not know when it has no name, or not a name" do
    for nameless <- [
          %{"schema" => %{"oneOf" => []}, "exit" => "sealed"},
          %{"name" => 42, "label" => "Hint", "schema" => %{}, "exit" => "sealed"},
          field("Hint", %{}, "sealed")
        ] do
      document = with_view(0, &update_in(&1, ["fields"], fn fields -> fields ++ [nameless] end))
      assert {:error, [_reason | _]} = read(document)
    end
  end

  # The role drops a field it leaves out from each row by its name.
  test "refuses a field by a name another field of its view has, whether it leaves or not" do
    for exit <- ["plain", "sealed"] do
      schema = leaf(["string", "null"], "id", %{"x-ehos-contract-refers-to" => "account"})
      again = field("account_id", schema, exit)
      document = with_view(0, &update_in(&1, ["fields"], fn fields -> fields ++ [again] end))
      index = length(hd(export_document()["views"])["fields"])

      assert read(document) ==
               {:error,
                [
                  "export document: /views/0/fields/#{index}/name: is account_id, which " <>
                    "another field of the view is"
                ]}
    end
  end

  # No schema reads a field of an exit EHOS does not know, so a small document can hold thousands.
  # This one takes 9 million reductions, and took 333 million, 1.6 s alone on a laptop, while each
  # name was compared with every one before it.
  test "looks for a repeated name among thousands of fields without comparing each with each" do
    unread = for n <- 1..9_000, do: %{"name" => "unread_#{n}", "exit" => "hashed"}
    many = with_view(0, &Map.update!(&1, "fields", fn fields -> fields ++ unread end))

    {reductions, {:ok, _kept}} = Reductions.counted(fn -> read(many) end)
    assert reductions < 30_000_000, "took #{reductions} reductions"
  end

  # The role reads a view by its name, and a promotion's review compares views by it.
  test "refuses a view by a name an earlier view has" do
    document = export_document()
    [first | _views] = document["views"]
    index = length(document["views"])

    assert read(%{document | "views" => document["views"] ++ [first]}) ==
             {:error,
              [
                "export document: /views/#{index}/name: is #{first["name"]}, which another view is"
              ]}
  end

  test "gives the role each exportable view by its table, and no other" do
    document = export_document()

    assert Document.entry(document, "accounts") == {:ok, %{entry: accounts(), dropped: []}}
    assert Document.entry(document, "audit_log") == :error
    assert Document.entry(document, "missing") == :error
    assert Document.exported_views(document) == 2
  end

  describe "the titles a document can show in place of a reference" do
    test "are the title fields of the document views keyed by the entities its references name" do
      document = export_document()
      {:ok, %{entry: entries}} = Document.entry(document, "entries")
      title = leaf("string", "string", %{"maxLength" => 200})

      assert Document.titles(document, entries) ==
               %{"account" => %{view: "accounts", schema: title}}

      # A reference in the key is the document's own id: it shows no title.
      {:ok, %{entry: accounts}} = Document.entry(document, "accounts")
      assert Document.titles(document, accounts) == %{}
    end

    test "are none for a person, whatever a document view keyed by the person shows" do
      members =
        view(
          "members",
          [
            field("member_id", member_id(), "pseudonym"),
            field("handle", leaf("string", "string"))
          ],
          ["member_id"],
          %{"document" => true, "title" => "handle"}
        )

      document = export_document(%{"views" => [entries(), accounts(), members]})
      assert {:ok, _kept} = read(document)
      {:ok, %{entry: entries}} = Document.entry(document, "entries")

      assert Map.keys(Document.titles(document, entries)) == ["account"]
    end

    # Its titles would join each pseudonym of the key to the reference's id in the clear.
    test "are none of a view whose key leaves as a pseudonym" do
      marked =
        leaf("string", "id", %{
          "x-ehos-contract-refers-to" => "account",
          "x-ehos-pseudonym" => "account"
        })

      target =
        update_in(
          accounts(),
          ["fields", Access.at(0)],
          &%{&1 | "exit" => "pseudonym", "schema" => marked}
        )

      document = export_document(%{"views" => [entries(), target]})
      {:ok, %{entry: entries}} = Document.entry(document, "entries")

      assert Document.titles(document, entries) == %{}
    end

    test "are none of a view that does not leave, or of a title that does not leave as it is" do
      refused = %{
        accounts()
        | "exportable" => false,
          "because" => "refused",
          "fields" => [],
          "format" => nil
      }

      for target <- [
            refused,
            put_in(accounts(), ["fields", Access.at(1), "exit"], "pseudonym"),
            put_in(accounts(), ["fields", Access.at(1), "exit"], "hashed"),
            put_in(accounts(), ["fields", Access.at(1), "personal_allowed"], true),
            %{accounts() | "title" => nil},
            %{accounts() | "document" => false, "title" => nil}
          ] do
        document = export_document(%{"views" => [entries(), target]})
        {:ok, %{entry: entries}} = Document.entry(document, "entries")

        assert Document.titles(document, entries) == %{}, inspect(target)
      end
    end
  end

  test "refuses a document larger than 1 MiB before decoding it" do
    bytes = String.duplicate(" ", Document.max_bytes() + 1)

    assert Document.read(bytes, "ledger") ==
             {:error,
              [
                "export document: the export document is 1048577 bytes; at most 1048576 are accepted"
              ]}
  end

  test "refuses what is not JSON, or not an object" do
    assert {:error, ["export document: the export document is not JSON: " <> _]} =
             Document.read("{", "ledger")

    assert Document.read("[]", "ledger") ==
             {:error, ["export document: the export document must be a JSON object"]}
  end

  test "refuses a NUL before any reason quotes the document" do
    document = with_view(0, &Map.put(&1, "label", "a\u0000b"))

    assert read(document) ==
             {:error,
              [
                "export document: the export document holds a NUL character (\\u0000), which " <>
                  "EHOS cannot store"
              ]}
  end

  test "refuses a document nested past the graph documents' depth" do
    deep = Enum.reduce(1..40, %{}, fn _level, inner -> %{"a" => inner} end)

    assert {:error, [reason]} = read(export_document(%{"extra" => deep}))
    assert reason =~ "nests deeper than 32 levels"
  end

  test "refuses another version, and a key the schema does not name" do
    assert {:error, reasons} = read(export_document(%{"schema" => "ehos.ei_export/v2"}))
    assert Enum.any?(reasons, &(&1 =~ "/schema"))

    assert {:error, reasons} = read(export_document(%{"extra" => 1}))
    assert Enum.any?(reasons, &(&1 =~ "extra"))
  end

  test "refuses a document of another application than the manifest's" do
    assert read(export_document(%{"application" => "orders"})) ==
             {:error,
              [
                "export document: /application: is orders, and the manifest deploys ledger; a " <>
                  "document describes the application it comes with"
              ]}
  end

  test "refuses a field whose schema the meta-schema refuses, at its place" do
    document = with_field(0, 0, &put_in(&1, ["schema", "oneOf"], []))

    assert {:error, reasons} = read(document)

    assert Enum.any?(
             reasons,
             &String.starts_with?(&1, "export document: /views/0/fields/0/schema")
           )
  end

  test "refuses a field that refers to a person without a pseudonym" do
    document =
      with_field(0, 1, fn field ->
        field
        |> Map.put("exit", "plain")
        |> update_in(["schema"], &Map.delete(&1, "x-ehos-pseudonym"))
      end)

    assert read(document) ==
             {:error,
              [
                "export document: /views/0/fields/1/schema: refers to member, a person, and " <>
                  "carries no x-ehos-pseudonym"
              ]}
  end

  test "refuses an entity that names a subject and is no person, or is one and names none" do
    entity = %{"name" => "patient", "label" => "Patient", "person" => false, "subject" => nil}
    with_entity = &export_document(%{"entities" => export_document()["entities"] ++ [&1]})

    assert {:ok, _kept} = read(with_entity.(entity))

    assert read(with_entity.(%{entity | "subject" => "patient"})) ==
             {:error,
              [
                "export document: /entities/2/person: is false, and the entity names the subject " <>
                  "patient, which only a person has"
              ]}

    assert read(with_entity.(%{entity | "person" => true})) ==
             {:error,
              [
                "export document: /entities/2/person: is true, and the entity names no subject, " <>
                  "which a person has"
              ]}
  end

  test "keeps an unmarked identifier only where the document lists what it refers to, or that it is plain" do
    unit = leaf("string", "id", %{"x-ehos-contract-refers-to" => "batch"})
    closed = %{"type" => "object", "additionalProperties" => false}

    parts =
      Map.merge(closed, %{"properties" => %{"scan" => leaf("string", "id")}, "required" => []})

    fields = [
      field("batch_id", unit),
      field("parts", %{"type" => "array", "items" => parts})
    ]

    views = [accounts(), view("batches", fields, ["batch_id"])]
    place = %{"view" => "batches", "field" => "parts", "path" => ["scan"]}
    unit = %{"view" => "batches", "field" => "batch_id", "path" => [], "refers_to" => "batch"}
    listed = Map.put(place, "exit", "plain")

    document = &export_document(%{"views" => views, "unit_ids" => &1, "untyped_ids" => &2})
    assert {:ok, _kept} = read(document.([unit], [listed]))

    not_listed =
      "export document: /views/1/fields/1/schema/items/properties/scan: is an identifier that " <>
        "refers to nothing and carries no x-ehos-pseudonym, and untyped_ids does not list it as " <>
        "leaving plain"

    for untyped <- [
          [],
          [%{listed | "exit" => "pseudonym"}],
          [%{listed | "path" => []}],
          [%{listed | "view" => "accounts"}]
        ] do
      assert read(document.([unit], untyped)) == {:error, [not_listed]}
    end

    assert {:error,
            ["export document: /views/1/fields/0/schema: refers to batch, which is no" <> _]} =
             read(document.([%{unit | "refers_to" => "shipment"}], [listed]))
  end

  test "refuses a key that names a field the view does not list, or one of many values" do
    assert read(with_view(0, &Map.put(&1, "key", ["missing"]))) ==
             {:error,
              [
                "export document: /views/0/key/0: names missing, which is not a field of the " <>
                  "view that leaves"
              ]}

    assert read(with_view(0, &Map.put(&1, "key", ["lines"]))) ==
             {:error,
              [
                "export document: /views/0/key/0: names lines, a field of more than one value; " <>
                  "a key's part is one"
              ]}
  end

  # The schema bounds no key's length. This one takes 8.5 million reductions, and took 78 million,
  # 1 s on a laptop, while the view's fields were put by name again for each name of the key.
  test "checks a key of thousands of names by reading the view's fields one time" do
    more = for n <- 1..1_000, do: field("more_#{n}", leaf("string", "string"))

    many =
      with_view(0, fn view ->
        %{view | "fields" => view["fields"] ++ more, "key" => List.duplicate("entry_id", 9_000)}
      end)

    {reductions, {:ok, _kept}} = Reductions.counted(fn -> read(many) end)
    assert reductions < 25_000_000, "took #{reductions} reductions"
  end

  test "refuses a key or a title that names an array or an object of one value" do
    codes = field("codes", %{"type" => "array", "items" => leaf("string", "string")})
    keyed = with_view(0, &%{&1 | "fields" => &1["fields"] ++ [codes], "key" => ["codes"]})

    assert read(keyed) ==
             {:error,
              [
                "export document: /views/0/key/0: names codes, a field of more than one value; " <>
                  "a key's part is one"
              ]}

    name = %{
      "type" => "object",
      "properties" => %{"text" => leaf("string", "string")},
      "required" => ["text"],
      "additionalProperties" => false
    }

    titled = with_field(1, 1, &Map.put(&1, "schema", name))

    assert read(titled) ==
             {:error,
              [
                "export document: /views/1/title: names name, a field of more than one value; " <>
                  "a title is one"
              ]}
  end

  test "refuses a document view's title that is no exported, plain, single, impersonal field" do
    titled = fn title -> with_view(1, &Map.put(&1, "title", title)) end

    assert read(titled.("missing")) ==
             {:error,
              [
                "export document: /views/1/title: names missing, which is not a field of the " <>
                  "view that leaves"
              ]}

    personal = with_field(1, 1, &Map.put(&1, "personal_allowed", true))

    assert read(personal) ==
             {:error,
              [
                "export document: /views/1/title: names name, a personal field; a title is not " <>
                  "personal"
              ]}

    pseudonymous =
      with_view(1, fn view ->
        view
        |> Map.put("title", "member_id")
        |> update_in(["fields"], &(&1 ++ [field("member_id", member_id(), "pseudonym")]))
      end)

    assert read(pseudonymous) ==
             {:error,
              [
                "export document: /views/1/title: names member_id, a field that leaves as a " <>
                  "pseudonym; a title leaves as it is"
              ]}
  end

  test "accepts a document view's date that is one plain date or timestamp, personal or not" do
    for {type, format} <- [{"date", "date"}, {"timestamp", "date-time"}],
        personal <- [false, true] do
      opened = leaf(["string", "null"], type, %{"format" => format})

      assert {:ok, _kept} =
               read(dated(field("opened", opened, "plain", %{"personal_allowed" => personal})))
    end
  end

  test "refuses a date that is no exported, plain date or timestamp" do
    assert read(with_view(1, &Map.put(&1, "date", "opened"))) ==
             {:error,
              [
                "export document: /views/1/date: names opened, which is not a field of the view " <>
                  "that leaves"
              ]}

    assert read(with_view(1, &Map.put(&1, "date", "name"))) ==
             {:error,
              [
                "export document: /views/1/date: names name, a field that is not one date or one " <>
                  "timestamp"
              ]}

    day = leaf("string", "date", %{"format" => "date"})
    marked = Map.put(day, "x-ehos-pseudonym", "member")

    assert read(dated(field("opened", marked, "pseudonym"))) ==
             {:error,
              [
                "export document: /views/1/date: names opened, a field that leaves as a " <>
                  "pseudonym; a date leaves as it is"
              ]}

    assert read(dated(field("opened", %{"type" => "array", "items" => day}))) ==
             {:error,
              [
                "export document: /views/1/date: names opened, a field that is not one date or " <>
                  "one timestamp"
              ]}
  end

  test "refuses a view that does not say its date, or that it has none" do
    assert {:error, [reason]} = read(with_view(1, &Map.delete(&1, "date")))
    assert reason =~ "/views/1"
    assert reason =~ "date"
  end

  test "accepts a document view whose documents are speech, and gives the role its medium" do
    document = with_view(1, &Map.put(&1, "medium", "transcript"))

    assert {:ok, %{document: ^document}} = read(document)

    assert {:ok, %{entry: %{"medium" => "transcript"}}} = Document.entry(document, "accounts")
  end

  test "refuses a title, a date and a medium of a view that is not read as documents" do
    given = %{"title" => "entry_id", "date" => "entry_id", "medium" => "transcript"}

    assert read(with_view(0, &Map.merge(&1, given))) ==
             {:error,
              [
                "export document: /views/0/title: is entry_id, and the view is not read as " <>
                  "documents; only a document has a title",
                "export document: /views/0/date: is entry_id, and the view is not read as " <>
                  "documents; only a document has a date",
                "export document: /views/0/medium: is transcript, and the view is not read as " <>
                  "documents; only a document has a medium"
              ]}
  end

  test "refuses a title of a view that is not read as documents, and does not leave either" do
    assert {:error, ["export document: /views/2/title: is entry_id, and the view" <> _]} =
             read(with_view(2, &Map.put(&1, "document", false)))
  end

  test "refuses a medium it does not know, and a view that does not say its medium" do
    assert {:error, ["export document: /views/1/medium: " <> _]} =
             read(with_view(1, &Map.put(&1, "medium", "email")))

    assert {:error, [reason]} = read(with_view(1, &Map.delete(&1, "medium")))
    assert reason =~ "/views/1"
    assert reason =~ "medium"
  end

  test "accepts any number of views with no table, which have no name and do not leave" do
    untabled = %{audit_log() | "name" => nil, "because" => "no_table"}
    second = %{untabled | "read_model" => "drafts", "contract" => "ledger.drafts"}

    assert {:ok, _kept} =
             read(export_document(%{"views" => [entries(), accounts(), untabled, second]}))
  end

  test "accepts two views of one table when neither leaves, and refuses them when one does" do
    refused = %{audit_log() | "because" => "refused"}
    second = %{refused | "read_model" => "audit_again", "contract" => "ledger.audit_again"}
    views = &export_document(%{"views" => [entries(), refused, second | &1]})
    assert {:ok, _kept} = read(views.([]))

    leaving = view("audit_log", entries()["fields"], ["entry_id"])

    assert read(views.([leaving])) ==
             {:error, ["export document: /views/3/name: is audit_log, which another view is"]}
  end

  # The role finds each row by its key and holds each page to the format, and its catalog names both.
  test "refuses a view that leaves with no key or no format" do
    assert read(with_view(0, &Map.merge(&1, %{"key" => [], "format" => nil}))) ==
             {:error,
              [
                "export document: /views/0/key: is empty, and the view leaves; a row is known by " <>
                  "its key",
                "export document: /views/0/format: is null, and the view leaves; each page of it " <>
                  "carries its format"
              ]}
  end

  test "refuses a view that leaves with no table, and one that does not leave and does not say why" do
    assert read(with_view(0, &Map.put(&1, "name", nil))) ==
             {:error,
              [
                "export document: /views/0/name: is null, and the view leaves; a view is read by " <>
                  "its table"
              ]}

    assert read(with_view(2, &Map.put(&1, "because", nil))) ==
             {:error,
              [
                "export document: /views/2/because: is null, and the view does not leave; it says " <>
                  "why"
              ]}
  end

  test "refuses two document views keyed by one entity" do
    second =
      Map.merge(accounts(), %{"name" => "accounts_again", "read_model" => "accounts_again"})

    document = export_document(%{"views" => [entries(), accounts(), second]})

    assert read(document) ==
             {:error,
              [
                "export document: /views/2/key: is keyed by account, as another document view is"
              ]}
  end

  test "accepts a document view that does not leave, whose title and date name no field, and its medium" do
    refused = %{audit_log() | "date" => "entered_on", "medium" => "transcript"}
    assert {:ok, _kept} = read(export_document(%{"views" => [entries(), refused]}))
  end

  # An application whose contract marks no read model for EI brings no document. So a document
  # EHOS keeps means that a view leaves, and with it the description of the business.
  test "refuses a document of which no view leaves" do
    for views <- [[], [audit_log()]] do
      assert read(export_document(%{"views" => views})) ==
               {:error,
                [
                  "export document: /views: no view of the document leaves; an application " <>
                    "that exports nothing brings no export document"
                ]}
    end
  end

  test "refuses a label, a title or a context's name with a character a person does not see" do
    document = with_field(0, 0, &Map.put(&1, "label", "Entry\u200Bid"))

    assert {:error, ["export document: /views/0/fields/0/label: holds a control" <> _]} =
             read(document)

    assert {:error, ["export document: /entities/0/label: holds a control" <> _]} =
             read(
               update_in(
                 export_document(),
                 ["entities", Access.at(0)],
                 &Map.put(&1, "label", "\n")
               )
             )
  end

  test "gives at most 50 reasons, each cut to 256 characters" do
    many = for n <- 1..60, do: field("f#{n}", %{"type" => "string"})
    document = with_view(0, &Map.put(&1, "fields", many ++ &1["fields"]))

    assert {:error, reasons} = read(document)
    assert length(reasons) == Document.max_reasons()
    assert Enum.all?(reasons, &(String.length(&1) <= Document.max_reason_length()))
  end
end
