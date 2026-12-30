defmodule Ehos.Ei.DocumentPageTest do
  # What the role makes of a page of documents the application answered: the checks of a document,
  # of its attributes, of each value as a person reads it and of its title, and the pseudonyms, on
  # a synthetic document view (`Ehos.Ei.DocumentsFixtures`).
  use ExUnit.Case, async: true

  alias Ehos.Ei.{DocumentPage, DocumentsFixtures, ViewsFixtures}

  @moduletag evidence: "D-EI"

  @read %{
    first: true,
    changes: false,
    read_at: nil,
    environment: "production",
    application: "paper-mill",
    recipient: ViewsFixtures.recipient(),
    generation: 1,
    master: ViewsFixtures.master()
  }
  @supplier "4f1c9e0a-7b3d-4c88-9e21-0a6b5d3c2f10"

  setup do
    %{entry: entry!(DocumentsFixtures.titles())}
  end

  test "gives each document as a person reads it, without its dropped field, a pseudonym in place of each marked leaf",
       c do
    page =
      DocumentsFixtures.page(
        [DocumentsFixtures.document("p-1"), DocumentsFixtures.document("p-2")],
        %{"next" => "app-cursor"}
      )

    assert DocumentPage.page(c.entry, @read, page) ==
             {:ok,
              %{
                documents: [DocumentsFixtures.answered("p-1"), DocumentsFixtures.answered("p-2")],
                next: "app-cursor"
              }}
  end

  test "a reference to a person is a pseudonym whatever the application sent, and whatever the person's document shows" do
    # Even were a title named for the person's entity, a marked leaf is checked as an id.
    entry =
      entry!(Map.put(DocumentsFixtures.titles(), "planner", %{"type" => "string"}))

    document =
      DocumentsFixtures.attribute_changed(
        DocumentsFixtures.document("p-1"),
        "owner_id",
        &%{&1 | "value" => "Jan Kowalski"}
      )

    assert {:ok, %{documents: [shown]}} =
             DocumentPage.page(
               entry,
               @read,
               DocumentsFixtures.page([document])
             )

    owner = Enum.find(shown.attributes, &(&1.field == "owner_id"))
    assert owner.value == ViewsFixtures.pseudonym(1, "ehos/person", "Jan Kowalski")
    refute inspect(shown) =~ "Jan Kowalski"
  end

  test "a reference shows its target's title only where a title is named for its entity; else it is its id",
       c do
    titled = put_value(DocumentsFixtures.document("p-1"), "supplier_id", "Northern Pulp")
    by_id = put_value(DocumentsFixtures.document("p-1"), "supplier_id", @supplier)

    # A title is named for a supplier: its title or its id.
    for document <- [titled, by_id] do
      assert {:ok, _page} = page(c.entry, document)
    end

    # The target view does not leave, or its title field does not leave as it is: the governance plane
    # names no title, so only the id passes.
    untitled = entry!(%{})
    assert {:ok, _page} = page(untitled, by_id)

    assert page(untitled, titled) ==
             invalid("a value of the field supplier_id is not valid against its schema")

    # No title is ever named for a warehouse.
    assert page(c.entry, put_value(DocumentsFixtures.document("p-1"), "warehouse_id", "Main")) ==
             invalid("a value of the field warehouse_id is not valid against its schema")
  end

  test "a title that is not valid against the title field's schema is not shown", c do
    long = put_value(DocumentsFixtures.document("p-1"), "supplier_id", String.duplicate("n", 121))

    assert page(c.entry, long) ==
             invalid("a value of the field supplier_id is not valid against its schema")
  end

  test "refuses an attribute of a field the view does not export, and a document without one of its fields",
       c do
    document = DocumentsFixtures.document("p-1")
    cost = %{"field" => "cost", "label" => "Cost", "type" => "integer", "value" => 7}

    for {changed, why} <- [
          {Map.update!(document, "attributes", &[cost | &1]),
           "a document has an attribute of 1 field that the view does not export: cost"},
          {Map.update!(document, "attributes", &tl/1),
           "a document has no attribute of 1 field of the view: product_id"},
          {Map.update!(document, "attributes", &[hd(&1) | &1]),
           "a document has two attributes of one field"},
          {Map.update!(document, "attributes", &[Map.delete(hd(&1), "label") | tl(&1)]),
           "an attribute is not an object of field, label, type and value"},
          {Map.update!(document, "attributes", &["product_id" | tl(&1)]),
           "an attribute is not an object of field, label, type and value"},
          {DocumentsFixtures.attribute_changed(document, "name", &%{&1 | "label" => "Title"}),
           "the attribute of the field name is not its field's label and type"},
          {DocumentsFixtures.attribute_changed(document, "name", &%{&1 | "type" => "text"}),
           "the attribute of the field name is not its field's label and type"}
        ] do
      assert page(c.entry, changed) == invalid(why), why
    end
  end

  test "shows an enum's value as its member's label, or its name where it has none", c do
    for {value, outcome} <- [
          {"Open", :ok},
          {"closed", :ok},
          {"open", :refused},
          {"Closed", :refused}
        ] do
      document = put_value(DocumentsFixtures.document("p-1"), "state", value)

      assert match?({:ok, _page}, page(c.entry, document)) == (outcome == :ok), value
    end
  end

  test "takes the title from the view's title field, or the key where it has none", c do
    document = DocumentsFixtures.document("p-1")
    unnamed = put_value(%{document | "title" => nil}, "name", nil)

    fields =
      Enum.map(DocumentsFixtures.entry()["fields"], fn
        %{"name" => "name"} = name -> put_in(name, ["schema", "type"], ["string", "null"])
        field -> field
      end)

    may_be_unnamed = entry!(DocumentsFixtures.titles(), %{"fields" => fields})
    assert {:ok, %{documents: [%{title: "p-1"}]}} = page(may_be_unnamed, unnamed)

    assert page(c.entry, %{document | "title" => 7}) ==
             invalid("a document's title is not valid against the schema of the field name")

    assert page(c.entry, %{document | "title" => String.duplicate("t", 201)}) ==
             invalid("a document's title is not valid against the schema of the field name")

    untitled = entry!(DocumentsFixtures.titles(), %{"title" => nil})

    assert {:ok, %{documents: [%{title: "p-1"}]}} =
             page(untitled, %{document | "title" => nil})

    assert page(untitled, document) ==
             invalid("a document has a title, and its view names no field that titles it")
  end

  test "withholds a document whose key or title is not what its own attributes show", c do
    document = DocumentsFixtures.document("p-1")

    assert page(c.entry, %{document | "key" => ["p-2"]}) ==
             invalid("a document's key is not the values of its key fields")

    for title <- ["Another name", nil] do
      assert page(c.entry, %{document | "title" => title}) ==
               invalid("a document's title is not the value of its field name")
    end

    # An enum's member stands in the key by its name, and in its attribute and a title by its label.
    # An identifier that leaves as a pseudonym stands in both as the application holds it.
    entry =
      entry!(DocumentsFixtures.titles(), %{
        "title" => "state",
        "key" => ["state", "owner_id"]
      })

    owner = Enum.find(document["attributes"], &(&1["field"] == "owner_id"))["value"]
    open = %{document | "key" => ["open", owner], "title" => "Open"} |> put_value("state", "Open")

    assert {:ok, %{documents: [%{key: ["open", hidden], title: "Open"}]}} = page(entry, open)
    assert hidden == ViewsFixtures.pseudonym(1, "ehos/person", owner)

    for {changed, why} <- [
          {%{open | "key" => ["closed", owner]},
           "a document's key is not the values of its key fields"},
          {%{open | "key" => ["open", owner <> "x"]},
           "a document's key is not the values of its key fields"},
          {%{open | "title" => "closed"},
           "a document's title is not the value of its field state"}
        ] do
      assert page(entry, changed) == invalid(why), inspect(changed["key"])
    end
  end

  # The attribute of a reference can show the title of the document it refers to, and the title of
  # this one is always the id.
  test "a title that is a reference is the id, whatever its attribute shows" do
    entry = entry!(DocumentsFixtures.titles(), %{"title" => "supplier_id"})
    document = %{DocumentsFixtures.document("p-1") | "title" => @supplier}

    for shown <- ["Northern Pulp", @supplier] do
      assert {:ok, %{documents: [%{title: @supplier}]}} =
               page(entry, put_value(document, "supplier_id", shown))
    end
  end

  # The document's own identifier, so a title there would be another document's.
  test "a key field shows its id, also where a title is named for its entity" do
    entry = entry!(DocumentsFixtures.titles(), %{"key" => ["supplier_id"]})
    document = %{DocumentsFixtures.document("p-1") | "key" => [@supplier]}

    assert {:ok, _page} = page(entry, put_value(document, "supplier_id", @supplier))

    assert page(entry, put_value(document, "supplier_id", "Northern Pulp")) ==
             invalid("a value of the field supplier_id is not valid against its schema")
  end

  test "takes the date from the value of the view's date field, or none", c do
    document = DocumentsFixtures.document("p-1")

    assert {:ok, %{documents: [%{date: "2026-12-21"}]}} = page(c.entry, document)

    assert {:ok, %{documents: [%{date: nil}]}} =
             page(c.entry, put_value(document, "produced_on", nil))

    undated = entry!(DocumentsFixtures.titles(), %{"date" => nil})
    assert {:ok, %{documents: [%{date: nil}]}} = page(undated, document)

    # A value that is no date is withheld with its page, so none is given as one.
    assert page(c.entry, put_value(document, "produced_on", "December")) ==
             invalid("a value of the field produced_on is not valid against its schema")
  end

  test "takes a timestamp as the date, as the application wrote it" do
    instant = %{
      "type" => ["string", "null"],
      "format" => "date-time",
      "x-ehos-contract-type" => "timestamp"
    }

    fields =
      Enum.map(DocumentsFixtures.entry()["fields"], fn field ->
        if field["name"] == "produced_on", do: %{field | "schema" => instant}, else: field
      end)

    entry = entry!(DocumentsFixtures.titles(), %{"fields" => fields})

    document =
      DocumentsFixtures.attribute_changed(
        DocumentsFixtures.document("p-1"),
        "produced_on",
        &%{&1 | "type" => "timestamp", "value" => "2026-12-21T14:05:00+01:00"}
      )

    assert {:ok, %{documents: [%{date: "2026-12-21T14:05:00+01:00"}]}} = page(entry, document)

    # An instant with no zone says no moment, so it is withheld.
    assert page(entry, put_value(document, "produced_on", "2026-12-21T14:05:00")) ==
             invalid("a value of the field produced_on is not valid against its schema")
  end

  test "refuses a page whose units alone are more than the role answers, and takes a smaller one" do
    # The application answers null, so its own page stays small whatever the units weigh.
    members =
      for n <- 1..200, into: %{} do
        {"m#{n}",
         %{
           "type" => "integer",
           "x-ehos-contract-type" => "integer",
           "x-ehos-contract-unit" => String.duplicate("u", 200)
         }}
      end

    counted = %{
      "type" => ["object", "null"],
      "properties" => members,
      "additionalProperties" => false
    }

    fields =
      Enum.map(DocumentsFixtures.entry()["fields"], fn field ->
        if field["name"] == "costs", do: %{field | "schema" => counted}, else: field
      end)

    entry = entry!(DocumentsFixtures.titles(), %{"fields" => fields})
    document = put_value(DocumentsFixtures.document("p-1"), "costs", nil)
    page = &DocumentPage.page(entry, @read, DocumentsFixtures.page(&1))

    assert page.(List.duplicate(document, 200)) == {:error, :answer_too_large}
    assert {:ok, %{documents: [_first, _second]}} = page.(List.duplicate(document, 2))
  end

  test "joins a key of several parts, each as text, for a document without a title" do
    key = DocumentsFixtures.entry()["key"] ++ ["warehouse_id"]
    entry = entry!(DocumentsFixtures.titles(), %{"title" => nil, "key" => key})
    document = %{DocumentsFixtures.document("p-1") | "title" => nil, "key" => ["p-1", 12]}

    assert {:ok, %{documents: [%{key: ["p-1", 12], title: "p-1/12"}]}} = page(entry, document)
  end

  test "withholds the whole page for one document that is not of the view's shape", c do
    document = DocumentsFixtures.document("p-1")

    for {changed, why} <- [
          {Map.put(document, "values", %{}),
           "a document is not an object of attributes, key, label and title"},
          {Map.delete(document, "title"),
           "a document is not an object of attributes, key, label and title"},
          {Map.delete(document, "attributes"),
           "a document is not an object of attributes, key, label and title"},
          {%{document | "label" => "Goods"}, "a document's label is not its view's label"},
          {%{document | "key" => ["p-1", "p-2"]},
           "a document's key does not have one part for each key field"},
          {%{document | "key" => "p-1"}, "a document's key is not a list"},
          {%{document | "key" => [1]},
           "a value of the field product_id is not valid against its schema"}
        ] do
      page = DocumentsFixtures.page([DocumentsFixtures.document("p-2"), changed])
      assert DocumentPage.page(c.entry, @read, page) == invalid(why), why
    end
  end

  test "withholds an answer that is not a page of documents, and one of another format", c do
    for answer <- [
          [],
          ViewsFixtures.page([]),
          Map.delete(DocumentsFixtures.page([]), "next"),
          "page"
        ] do
      assert DocumentPage.page(c.entry, @read, answer) ==
               invalid("the answer is not a page of documents with a format and a next")
    end

    other = DocumentsFixtures.page([], %{"format" => "sha256:older"})

    assert DocumentPage.page(c.entry, @read, other) ==
             {:error, :format_changed}
  end

  test "refuses an entry it cannot read with, and says why" do
    view = DocumentsFixtures.entry()

    for {entry, why} <- [
          {%{view | "document" => false}, "the view is not a document view"},
          {Map.delete(view, "document"), "the view is not a document view"},
          {put_in(view, ["fields", Access.at(1), "exit"], "pseudonym"),
           "the title names name, which is not a plain field of no one's personal data"},
          {put_in(view, ["fields", Access.at(1), "personal_allowed"], true),
           "the title names name, which is not a plain field of no one's personal data"},
          {%{view | "title" => "note"},
           "the title names note, which is not a plain field of no one's personal data"},
          {%{view | "title" => 7}, "the view's title is not the name of a field"},
          {%{view | "date" => "note"},
           "the date names \"note\", which is not a plain date or timestamp"},
          {%{view | "date" => "name"},
           "the date names \"name\", which is not a plain date or timestamp"},
          {put_in(
             view,
             ["fields", Access.filter(&(&1["name"] == "produced_on")), "exit"],
             "pseudonym"
           ), "the date names \"produced_on\", which is not a plain date or timestamp"},
          {%{view | "date" => "owner_id"},
           "the date names \"owner_id\", which is not a plain date or timestamp"},
          {Map.delete(view, "key"), "the view has no key or no fields"}
        ] do
      assert DocumentPage.entry(
               entry,
               DocumentsFixtures.dropped(),
               DocumentsFixtures.format(),
               %{}
             ) ==
               {:error, why},
             why
    end

    title = %{"supplier" => %{"type" => "string", "format" => "uuid"}}

    assert DocumentPage.entry(view, [], DocumentsFixtures.format(), title) ==
             {:error, "the schema of field supplier_id cannot be built"}
  end

  defp entry!(titles, changes \\ %{}) do
    {:ok, entry} =
      DocumentsFixtures.entry()
      |> Map.merge(changes)
      |> DocumentPage.entry(DocumentsFixtures.dropped(), DocumentsFixtures.format(), titles)

    entry
  end

  defp page(entry, document),
    do: DocumentPage.page(entry, @read, DocumentsFixtures.page([document]))

  defp put_value(document, field, value),
    do: DocumentsFixtures.attribute_changed(document, field, &%{&1 | "value" => value})

  defp invalid(why), do: {:error, {:invalid_value, why}}
end
