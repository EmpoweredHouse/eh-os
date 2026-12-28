defmodule Ehos.EiExport.ChangesTest do
  # D-EI: what a promotion's review shows of the export, production's document against the
  # candidate's, value by value, and the personal values that start to leave or leave as they are,
  # which widen authority (D-119).
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Ehos.EiExportFixtures

  alias Ehos.EiExport

  @moduletag evidence: "D-EI"

  defp with_view(document, name, fun),
    do:
      update_in(document, ["views"], fn views ->
        Enum.map(views, &if(&1["name"] == name, do: fun.(&1), else: &1))
      end)

  defp with_field(document, view, field, fun),
    do:
      with_view(
        document,
        view,
        &update_in(&1, ["fields"], fn fields -> on(fields, field, fun) end)
      )

  defp on(fields, name, fun),
    do: Enum.map(fields, &if(&1["name"] == name, do: fun.(&1), else: &1))

  defp add_field(document, view, field),
    do: with_view(document, view, &update_in(&1, ["fields"], fn fields -> fields ++ [field] end))

  defp email, do: field("email", leaf("string", "string"), "plain", %{"personal_allowed" => true})

  defp views(changes), do: Enum.map(changes.views, &{&1.view, &1.change})

  defp values(view), do: Enum.map(view.fields, &{&1.field, &1.path, &1.change, &1.from, &1.to})

  test "against no document, each view that leaves starts with every value, and a blocked one is not shown" do
    changes = EiExport.changes(nil, export_document())

    assert views(changes) == [{"entries", "starts"}, {"accounts", "starts"}]

    assert [
             %{contract: "ledger.entries", read_model: "entries"} = entries,
             accounts
           ] = changes.views

    assert values(entries) == [
             {"entry_id", [], "starts", nil, "plain"},
             {"member_id", [], "starts", nil, "pseudonym"},
             {"account_id", [], "starts", nil, "plain"},
             {"lines", ["amount"], "starts", nil, "plain"},
             {"lines", ["kind"], "starts", nil, "plain"}
           ]

    assert entries.document == %{from: false, to: false}
    assert accounts.document == %{from: false, to: true}
    refute changes.widens
  end

  test "a view that stops leaving lists no value, and a document that lets no view out stops each" do
    assert views(EiExport.changes(export_document(), nil)) == [
             {"entries", "stops"},
             {"accounts", "stops"}
           ]

    assert Enum.all?(EiExport.changes(export_document(), nil).views, &(&1.fields == []))

    blocked = with_view(export_document(), "accounts", &%{&1 | "exportable" => false})

    assert [%{view: "accounts", change: "stops", document: %{from: true, to: false}}] =
             EiExport.changes(export_document(), blocked).views
  end

  test "a personal value that starts to leave is marked and widens, on its entry and on the whole" do
    candidate = add_field(export_document(), "entries", email())

    assert %{views: [%{view: "entries", change: "changes", fields: [value]}], widens: true} =
             EiExport.changes(export_document(), candidate)

    assert %{field: "email", path: [], change: "starts", to: "plain"} = value
    assert %{personal: true, widens: true} = value
    assert EiExport.personal_started(export_document(), candidate) == ["entries.email"]
    assert EiExport.personal_started(nil, candidate) == ["entries.email"]
    assert EiExport.personal_started(candidate, candidate) == []
  end

  test "a personal mark that comes or goes on a value that keeps leaving is listed, and does not widen" do
    production = add_field(export_document(), "entries", %{email() | "personal_allowed" => false})
    candidate = add_field(export_document(), "entries", email())

    assert %{views: [%{fields: [value]}], widens: false} =
             EiExport.changes(production, candidate)

    assert %{field: "email", change: "personal", from: "plain", to: "plain", personal: true} =
             value

    refute value.widens
    assert EiExport.personal_started(production, candidate) == []

    assert [%{fields: [%{change: "personal", personal: false}]}] =
             EiExport.changes(candidate, production).views
  end

  test "a value that leaves as it is where it was a pseudonym widens, marked personal or not; the other way does not" do
    marked = leaf("string", "string", %{"x-ehos-pseudonym" => "untyped:id"})

    for personal <- [true, false] do
      pseudonym = field("contact", marked, "pseudonym", %{"personal_allowed" => personal})
      plain = %{pseudonym | "exit" => "plain", "schema" => leaf("string", "string")}
      production = add_field(export_document(), "entries", pseudonym)
      candidate = add_field(export_document(), "entries", plain)

      assert %{views: [%{fields: [value]}], widens: true} =
               EiExport.changes(production, candidate)

      assert value == %{
               field: "contact",
               path: [],
               label: "Contact",
               change: "exit",
               from: "pseudonym",
               to: "plain",
               personal: personal,
               free_text: false,
               untyped_id: false,
               widens: true
             }

      assert EiExport.personal_started(production, candidate) == ["entries.contact"]

      assert %{views: [%{fields: [back]}], widens: false} =
               EiExport.changes(candidate, production)

      assert back == %{value | from: "plain", to: "pseudonym", widens: false}
    end
  end

  test "each value of a composite field leaves its own way, and one that starts inside it is listed" do
    schedule = %{
      "type" => "object",
      "properties" => %{
        "by" => leaf("string", "id", %{"x-ehos-pseudonym" => "untyped:id"}),
        "at" => leaf("string", "date"),
        "slot" => leaf("integer", "integer")
      },
      "additionalProperties" => false
    }

    candidate = add_field(export_document(), "entries", field("schedule", schedule, "pseudonym"))

    assert [%{fields: values}] = EiExport.changes(export_document(), candidate).views

    assert Enum.map(values, &{&1.path, &1.to}) == [
             {["at"], "plain"},
             {["by"], "pseudonym"},
             {["slot"], "plain"}
           ]

    unblocked =
      with_field(export_document(), "entries", "lines", fn lines ->
        put_in(lines, ["schema", "items", "properties", "memo"], leaf("string", "string"))
      end)

    assert [%{view: "entries", change: "changes", fields: [memo]}] =
             EiExport.changes(export_document(), unblocked).views

    assert {memo.field, memo.path, memo.change, memo.to} == {"lines", ["memo"], "starts", "plain"}
  end

  test "a value that leaves on both sides is shown when its exit changes, not its label or schema" do
    production = export_document()

    exit =
      with_field(production, "entries", "account_id", fn field ->
        %{field | "exit" => "pseudonym"}
        |> put_in(["schema", "x-ehos-pseudonym"], "account")
      end)

    schema = with_field(production, "accounts", "name", &put_in(&1, ["schema", "maxLength"], 80))
    label = with_field(production, "entries", "entry_id", &%{&1 | "label" => "Entry number"})

    assert [%{fields: [%{field: "account_id", change: "exit", from: "plain", to: "pseudonym"}]}] =
             EiExport.changes(production, exit).views

    assert EiExport.changes(production, schema).views == []
    assert EiExport.changes(production, label).views == []
  end

  test "a view is listed when only whether it is read as documents changes" do
    candidate =
      with_view(export_document(), "entries", &Map.merge(&1, %{"document" => true}))

    assert [%{view: "entries", change: "changes", fields: [], document: document}] =
             EiExport.changes(export_document(), candidate).views

    assert document == %{from: false, to: true}
  end

  # The same values leave, so the approver is asked for nothing more.
  test "a view is not listed when only its title, its date or its medium changes" do
    for {key, value} <- [{"title", nil}, {"date", "name"}, {"medium", "transcript"}] do
      candidate = with_view(export_document(), "accounts", &Map.put(&1, key, value))

      assert EiExport.changes(export_document(), candidate) == %{views: [], widens: false}, key
    end
  end

  test "a field stops leaving where it was, and a field of an exit EHOS does not know does not leave" do
    candidate = with_field(export_document(), "entries", "lines", &%{&1 | "exit" => "hashed"})

    assert [%{view: "entries", change: "changes"} = view] =
             EiExport.changes(export_document(), candidate).views

    assert values(view) == [
             {"lines", ["amount"], "stops", "plain", nil},
             {"lines", ["kind"], "stops", "plain", nil}
           ]
  end

  test "marks a value a person writes where its leaf carries the contract's mark, at any depth" do
    changes = EiExport.changes(nil, export_document())
    assert for(view <- changes.views, value <- view.fields, value.free_text, do: value) == []

    note = %{
      "type" => "object",
      "properties" => %{
        "text" => leaf("string", "string", %{"x-ehos-contract-text" => true}),
        "code" => leaf("string", "string")
      },
      "additionalProperties" => false
    }

    candidate = add_field(export_document(), "entries", field("note", note))

    assert [%{fields: values}] = EiExport.changes(export_document(), candidate).views
    assert Enum.map(values, &{&1.path, &1.free_text}) == [{["code"], false}, {["text"], true}]
  end

  test "marks an identifier with no referent, however it leaves, in a field that leaves" do
    plain = %{"view" => "entries", "field" => "account_id", "path" => [], "exit" => "plain"}
    pseudonym = %{plain | "field" => "member_id", "exit" => "pseudonym"}
    unread = %{plain | "view" => "audit_log", "field" => "entry_id"}
    candidate = export_document(%{"untyped_ids" => [plain, pseudonym, unread]})

    assert [entries, _accounts] = EiExport.changes(nil, candidate).views

    assert for(value <- entries.fields, value.untyped_id, do: {value.field, value.to})
           |> Enum.sort() == [{"account_id", "plain"}, {"member_id", "pseudonym"}]

    assert [%{fields: [%{field: "account_id", change: "stops", untyped_id: true}]}] =
             EiExport.changes(
               candidate,
               with_field(candidate, "entries", "account_id", &%{&1 | "exit" => "hashed"})
             ).views
  end

  describe "for any document" do
    property "one compared with itself changes nothing and widens nothing" do
      check all document <- document() do
        assert EiExport.changes(document, document) == %{views: [], widens: false}
        assert EiExport.personal_started(document, document) == []
      end
    end

    property "what starts one way stops the other, a view or a value" do
      check all from <- document(), to <- document() do
        forward = EiExport.changes(from, to)
        back = EiExport.changes(to, from)

        assert places(forward, "starts") == places(back, "stops")
        assert places(forward, "stops") == places(back, "starts")
      end
    end

    property "the whole widens exactly when a value does: a personal one that starts, or any that goes plain" do
      check all from <- document(), to <- document() do
        changes = EiExport.changes(from, to)
        widening = for view <- changes.views, value <- view.fields, value.widens, do: value

        assert changes.widens == (widening != [])

        assert Enum.all?(
                 widening,
                 &((&1.change == "starts" and &1.personal) or
                     (&1.change == "exit" and &1.to == "plain"))
               )
      end
    end
  end

  # The views that start or stop, and the values that start or stop in a view on both sides.
  defp places(changes, change) do
    views = for view <- changes.views, view.change == change, do: {view.view}

    values =
      for view <- changes.views,
          view.change == "changes",
          value <- view.fields,
          value.change == change,
          do: {view.view, value.field, value.path}

    Enum.sort(views ++ values)
  end

  # The fixture's document, each view exportable or not and read as documents or not, each field
  # kept or not, with either exit and either personal mark, and an identifier with no referent on
  # any field, plain or not.
  defp document do
    gen all views <- fixed_list(Enum.map(export_document()["views"], &view/1)),
            ids <- list_of(untyped_id(views), max_length: 3) do
      export_document(%{"views" => views, "untyped_ids" => ids})
    end
  end

  defp view(view) do
    gen all exportable <- boolean(),
            document <- boolean(),
            fields <- fixed_list(Enum.map(view["fields"] ++ [email()], &maybe_field/1)) do
      Map.merge(view, %{
        "exportable" => exportable,
        "document" => document,
        "fields" => Enum.reject(fields, &is_nil/1)
      })
    end
  end

  defp maybe_field(field) do
    gen all kept <- boolean(),
            exit <- member_of(["plain", "pseudonym"]),
            personal <- boolean() do
      if kept,
        do: %{
          field
          | "exit" => exit,
            "personal_allowed" => personal,
            "schema" => marked(field["schema"], exit)
        }
    end
  end

  # A field's one leaf carries a marker exactly when the field leaves as a pseudonym; a composite
  # value stays as the fixture has it.
  defp marked(%{"type" => type} = schema, _exit) when type in ["array", "object"], do: schema
  defp marked(leaf, "pseudonym"), do: Map.put_new(leaf, "x-ehos-pseudonym", "untyped:id")
  defp marked(leaf, "plain"), do: Map.delete(leaf, "x-ehos-pseudonym")

  defp untyped_id(views) do
    fields = for view <- views, field <- view["fields"], do: {view["name"], field["name"]}

    gen all {view, field} <- member_of([{"entries", "entry_id"} | fields]),
            exit <- member_of(["plain", "pseudonym"]) do
      %{"view" => view, "field" => field, "path" => [], "exit" => exit}
    end
  end
end
