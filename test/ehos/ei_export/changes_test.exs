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

  defp reason_enum, do: leaf("string", "enum", %{"enum" => ["lost", "stolen"]})

  defp views(changes), do: Enum.map(changes.views, &{&1.view, &1.change})

  defp views_of(changes, name), do: Enum.filter(changes.views, &(&1.view == name))

  defp values(view), do: Enum.map(view.fields, &{&1.field, &1.path, &1.change, &1.from, &1.to})

  test "against no document, each view that leaves starts with every value, and one that does not leave is not shown" do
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

  # The description of the application's business leaves while one of its views does (D-EI), so the
  # person who approves a promotion reads that it starts, or that it stops.
  test "the business description starts to leave with the first view, and stops with the last" do
    one = update_in(export_document(), ["views"], &Enum.take(&1, 1))

    for {production, candidate, description} <- [
          {nil, one, %{from: false, to: true}},
          {one, export_document(), %{from: true, to: true}},
          {export_document(), nil, %{from: true, to: false}},
          {nil, nil, %{from: false, to: false}}
        ] do
      assert EiExport.changes(production, candidate).description == description
    end
  end

  test "a view that stops leaving lists each value as it left, and a document that lets no view out stops each" do
    assert views(EiExport.changes(export_document(), nil)) == [
             {"entries", "stops"},
             {"accounts", "stops"}
           ]

    assert [entries, _accounts] = EiExport.changes(export_document(), nil).views

    assert values(entries) == [
             {"entry_id", [], "stops", "plain", nil},
             {"member_id", [], "stops", "pseudonym", nil},
             {"account_id", [], "stops", "plain", nil},
             {"lines", ["amount"], "stops", "plain", nil},
             {"lines", ["kind"], "stops", "plain", nil}
           ]

    refute EiExport.changes(export_document(), nil).widens

    refused = with_view(export_document(), "accounts", &%{&1 | "exportable" => false})

    assert [%{view: "accounts", change: "stops", document: %{from: true, to: false}}] =
             EiExport.changes(export_document(), refused).views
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
               pseudonym: %{from: "untyped:id", to: nil},
               elsewhere: false,
               personal: personal,
               free_text: false,
               untyped_id: false,
               widens: true
             }

      assert EiExport.personal_started(production, candidate) == ["entries.contact"]

      assert %{views: [%{fields: [back]}], widens: false} =
               EiExport.changes(candidate, production)

      assert back == %{
               value
               | from: "plain",
                 to: "pseudonym",
                 pseudonym: %{from: nil, to: "untyped:id"},
                 widens: false
             }
    end
  end

  # The same name says nothing of what leaves under it, so the approver reads both values.
  test "a value that becomes another under its name stops, and beside it the new one starts" do
    text = %{"x-ehos-contract-text" => true}
    account = %{"x-ehos-contract-refers-to" => "account"}

    for {what, exit, before, now} <- [
          {"contract type", "plain", reason_enum(), leaf("string", "string")},
          {"text a person writes", "plain", leaf("string", "string"),
           leaf("string", "string", text)},
          {"entity it refers to", "plain", leaf("string", "id", account),
           leaf("string", "id", %{account | "x-ehos-contract-refers-to" => "shop"})},
          {"entity of its pseudonym", "pseudonym", member_id(),
           %{member_id() | "x-ehos-pseudonym" => "ehos.person"}}
        ] do
      production = add_field(export_document(), "entries", field("reason", before, exit))
      candidate = add_field(export_document(), "entries", field("reason", now, exit))

      assert %{views: [%{change: "changes"} = view], widens: false} =
               EiExport.changes(production, candidate)

      assert values(view) == [
               {"reason", [], "stops", exit, nil},
               {"reason", [], "starts", nil, exit}
             ],
             what

      assert EiExport.personal_started(production, candidate) == [], what
    end
  end

  test "an enum that becomes text a person writes is marked as text, and widens when it is personal" do
    text = leaf("string", "string", %{"x-ehos-contract-text" => true})
    production = add_field(export_document(), "entries", field("reason", reason_enum()))

    for personal <- [false, true] do
      now = field("reason", text, "plain", %{"personal_allowed" => personal})
      candidate = add_field(export_document(), "entries", now)

      assert %{views: [%{fields: values}], widens: ^personal} =
               EiExport.changes(production, candidate)

      stops = %{
        field: "reason",
        path: [],
        label: "Reason",
        change: "stops",
        from: "plain",
        to: nil,
        pseudonym: %{from: nil, to: nil},
        elsewhere: false,
        personal: false,
        free_text: false,
        untyped_id: false,
        widens: false
      }

      assert values == [
               stops,
               %{
                 stops
                 | change: "starts",
                   from: nil,
                   to: "plain",
                   personal: personal,
                   free_text: true,
                   widens: personal
               }
             ]

      assert EiExport.personal_started(production, candidate) ==
               if(personal, do: ["entries.reason"], else: [])
    end
  end

  # The old value's mark says nothing of the new one: nobody approved that personal text leaves.
  test "a personal value that becomes another personal value widens" do
    personal = %{"personal_allowed" => true}
    text = leaf("string", "string", %{"x-ehos-contract-text" => true})
    before = field("reason", reason_enum(), "plain", personal)
    production = add_field(export_document(), "entries", before)
    candidate = add_field(export_document(), "entries", field("reason", text, "plain", personal))

    assert %{views: [%{fields: [stops, starts]}], widens: true} =
             EiExport.changes(production, candidate)

    assert {stops.change, stops.personal, stops.widens} == {"stops", true, false}
    assert {starts.change, starts.personal, starts.widens} == {"starts", true, true}
    assert EiExport.personal_started(production, candidate) == ["entries.reason"]
  end

  test "a reference that becomes an identifier with no referent stops, and the identifier is marked" do
    untyped = %{"view" => "entries", "field" => "account_id", "path" => [], "exit" => "plain"}

    candidate =
      export_document()
      |> Map.put("untyped_ids", [untyped])
      |> with_field("entries", "account_id", &%{&1 | "schema" => leaf("string", "id")})

    assert [%{fields: [stops, starts]}] = EiExport.changes(export_document(), candidate).views
    assert {stops.change, stops.untyped_id} == {"stops", false}
    assert {starts.change, starts.to, starts.untyped_id} == {"starts", "plain", true}

    # The document's list alone tells it: the leaf can stay as it was.
    unlisted = %{candidate | "untyped_ids" => []}

    assert [%{fields: [%{change: "stops"}, %{change: "starts", untyped_id: true}]}] =
             EiExport.changes(unlisted, candidate).views
  end

  test "the two entries of another value stand where the new one is, before what stops elsewhere" do
    kind = &put_in(&1, ["schema", "items", "properties", "kind"], leaf("string", "string"))

    candidate =
      export_document()
      |> with_field("entries", "lines", kind)
      |> with_view("entries", &update_in(&1, ["fields"], fn [_id | fields] -> fields end))
      |> add_field("entries", field("note", leaf("string", "string")))

    assert [entries] = EiExport.changes(export_document(), candidate).views

    assert values(entries) == [
             {"lines", ["kind"], "stops", "plain", nil},
             {"lines", ["kind"], "starts", nil, "plain"},
             {"note", [], "starts", nil, "plain"},
             {"entry_id", [], "stops", "plain", nil}
           ]
  end

  # Production's pseudonym is what shows that the value named someone, so the entry keeps both exits.
  test "a pseudonym that leaves as it is stays one change of exit, whatever else changed about it" do
    production =
      add_field(export_document(), "entries", field("contact", member_id(), "pseudonym"))

    text = leaf("string", "string", %{"x-ehos-contract-text" => true})
    candidate = add_field(export_document(), "entries", field("contact", text))

    assert %{views: [%{fields: [value]}], widens: true} = EiExport.changes(production, candidate)

    assert %{change: "exit", from: "pseudonym", to: "plain", free_text: true, widens: true} =
             value

    assert EiExport.personal_started(production, candidate) == ["entries.contact"]
  end

  test "a value that becomes another one as a pseudonym stops, and the new one widens when it is personal" do
    production = add_field(export_document(), "entries", field("handled_by", reason_enum()))
    person = leaf("string", "string", %{"x-ehos-pseudonym" => "ehos.person"})

    for personal <- [false, true] do
      now = field("handled_by", person, "pseudonym", %{"personal_allowed" => personal})
      candidate = add_field(export_document(), "entries", now)

      assert %{views: [%{fields: [stops, starts]} = view], widens: ^personal} =
               EiExport.changes(production, candidate)

      assert values(view) == [
               {"handled_by", [], "stops", "plain", nil},
               {"handled_by", [], "starts", nil, "pseudonym"}
             ]

      assert {stops.widens, starts.personal, starts.widens} == {false, personal, personal}

      assert EiExport.personal_started(production, candidate) ==
               if(personal, do: ["entries.handled_by"], else: [])
    end
  end

  # A pseudonym is never text a person writes, and `ehos.person` is an entity, so an identifier
  # loses both marks as it starts to leave as one: they do not make it another value.
  test "an identifier that leaves as a pseudonym where it left as it is lets out less, also when it is now personal" do
    text = leaf("string", "string", %{"x-ehos-contract-text" => true})
    untyped = %{"view" => "entries", "field" => "person", "path" => [], "exit" => "plain"}

    for {what, before, ids, domain} <- [
          {"text", text, [], "ehos.person"},
          {"an id with no referent", leaf("string", "id"), [untyped], "ehos.person"},
          {"a reference", Map.delete(member_id(), "x-ehos-pseudonym"), [], "member"}
        ] do
      now = before |> Map.delete("x-ehos-contract-text") |> Map.put("x-ehos-pseudonym", domain)

      production =
        export_document(%{"untyped_ids" => ids})
        |> add_field("entries", field("person", before))

      candidate =
        add_field(
          export_document(),
          "entries",
          field("person", now, "pseudonym", %{"personal_allowed" => true})
        )

      assert %{views: [%{fields: [value]}], widens: false} =
               EiExport.changes(production, candidate),
             what

      assert %{change: "exit", from: "plain", to: "pseudonym", personal: true, widens: false} =
               value,
             what

      assert EiExport.personal_started(production, candidate) == [], what
    end
  end

  test "a value whose label, unit, words, bounds or null alone change, or that becomes a list, is the same value" do
    amount = leaf("integer", "integer", %{"minimum" => 0, "x-ehos-contract-unit" => "cents"})

    for {what, before, now} <- [
          {"unit", amount, %{amount | "x-ehos-contract-unit" => "euros"}},
          {"bound", amount, %{amount | "minimum" => 1}},
          {"null", amount, %{amount | "type" => ["integer", "null"]}},
          {"list", amount, %{"type" => "array", "items" => amount}},
          {"words", reason_enum(), %{reason_enum() | "enum" => ["lost", "stolen", "broken"]}},
          {"words' labels", reason_enum(),
           Map.put(reason_enum(), "x-ehos-contract-enum-labels", %{"lost" => "Missing"})}
        ] do
      production = add_field(export_document(), "entries", field("value", before))
      candidate = add_field(export_document(), "entries", field("value", now))

      assert EiExport.changes(production, candidate) == %{
               description: %{from: true, to: true},
               views: [],
               widens: false
             },
             what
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

    with_memo =
      with_field(export_document(), "entries", "lines", fn lines ->
        put_in(lines, ["schema", "items", "properties", "memo"], leaf("string", "string"))
      end)

    assert [%{view: "entries", change: "changes", fields: [memo]}] =
             EiExport.changes(export_document(), with_memo).views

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

      assert %{views: [], widens: false} = EiExport.changes(export_document(), candidate), key
    end
  end

  test "a view behind whose name another contract or read model stands stops, and right after it the new one starts" do
    for other <- [%{"contract" => "ledger.other"}, %{"read_model" => "other"}] do
      candidate = with_view(export_document(), "entries", &Map.merge(&1, other))
      changes = EiExport.changes(export_document(), candidate)

      assert views(changes) == [{"entries", "stops"}, {"entries", "starts"}]
      assert [old, new] = changes.views

      assert {old.contract, old.read_model} == {"ledger.entries", "entries"}

      assert %{"contract" => new.contract, "read_model" => new.read_model} ==
               Map.merge(%{"contract" => "ledger.entries", "read_model" => "entries"}, other)

      assert [%{fields: every}] = views_of(EiExport.changes(nil, candidate), "entries")
      assert new.fields == every

      assert old.fields ==
               Enum.map(every, fn value ->
                 pseudonym = %{from: value.pseudonym.to, to: nil}
                 stops = %{value | change: "stops", from: value.to, to: nil, widens: false}
                 %{stops | pseudonym: pseudonym}
               end)

      refute changes.widens
    end
  end

  test "a view that another read model took over says of each whether it is read as documents" do
    production = with_view(export_document(), "entries", &%{&1 | "document" => true})
    candidate = with_view(production, "entries", &%{&1 | "read_model" => "other"})

    assert [old, new] = EiExport.changes(production, candidate).views
    assert {old.document, new.document} == {%{from: true, to: false}, %{from: false, to: true}}
  end

  test "a personal value of a read model that took another's place widens, also where the other let one out" do
    production = add_field(export_document(), "entries", email())
    candidate = with_view(production, "entries", &%{&1 | "read_model" => "other"})

    assert EiExport.personal_started(production, candidate) == ["entries.email"]
    assert EiExport.changes(production, candidate).widens
  end

  test "a value that production lets out as a pseudonym widens when it leaves as it is from the read model that took the place" do
    production = export_document()

    candidate =
      production
      |> with_field("entries", "member_id", fn member ->
        %{member | "exit" => "plain", "schema" => leaf("string", "id")}
      end)
      |> with_view("entries", &%{&1 | "read_model" => "other"})

    assert [%{change: "stops"}, %{change: "starts", fields: values}] =
             EiExport.changes(production, candidate).views

    assert [%{change: "exit", from: "pseudonym", to: "plain", personal: false, elsewhere: true}] =
             Enum.filter(values, & &1.widens)

    assert Enum.map(values, & &1.field) == ~w(entry_id member_id account_id lines lines)
    assert EiExport.personal_started(production, candidate) == ["entries.member_id"]
  end

  test "names whose pseudonym a value is on each side, also where it changes" do
    of = fn change -> {change.change, change.from, change.to, change.pseudonym} end
    marked = &put_in(&1, ["schema", "x-ehos-pseudonym"], "ehos.person")
    candidate = with_field(export_document(), "entries", "member_id", marked)

    assert [%{fields: fields}] = EiExport.changes(export_document(), candidate).views

    assert Enum.map(fields, of) == [
             {"stops", "pseudonym", nil, %{from: "member", to: nil}},
             {"starts", nil, "pseudonym", %{from: nil, to: "ehos.person"}}
           ]

    plain = fn member ->
      schema = Map.delete(member["schema"], "x-ehos-pseudonym")
      %{member | "exit" => "plain", "schema" => schema}
    end

    named = with_field(export_document(), "entries", "member_id", plain)
    exit = {"exit", "pseudonym", "plain", %{from: "member", to: nil}}

    # The last also where production had no document in force, by the entity in another view.
    renamed = with_view(named, "entries", &%{&1 | "name" => "entries_2"})

    for {from, to, let_out} <- [
          {export_document(), named, []},
          {nil, named, [export_document()]},
          {nil, renamed, [export_document()]}
        ] do
      assert [^exit] =
               for(
                 view <- EiExport.changes(from, to, let_out).views,
                 %{field: "member_id"} = value <- view.fields,
                 do: of.(value)
               )
    end

    assert [%{fields: [back]}] = EiExport.changes(named, export_document()).views
    assert of.(back) == {"exit", "plain", "pseudonym", %{from: nil, to: "member"}}
  end

  describe "an identifier that was a pseudonym for recipients" do
    # The contract no longer says that a member is a person, and so nothing marks the identifier.
    defp member_named(document) do
      document
      |> Map.update!("entities", fn entities ->
        on(entities, "member", &%{&1 | "person" => false, "subject" => nil})
      end)
      |> with_field("entries", "member_id", fn member ->
        schema = Map.delete(member["schema"], "x-ehos-pseudonym")
        %{member | "exit" => "plain", "schema" => schema}
      end)
    end

    defp under(document, view, name),
      do: with_view(document, view, &%{&1 | "name" => name, "read_model" => name})

    defp untyped_id, do: leaf("string", "id", %{"x-ehos-pseudonym" => "untyped:id"})

    # A view of one field, and what of the views of a candidate widens against those let out.
    defp of_table(table, read_model, field) do
      %{"views" => views} = export_document()
      entries = Enum.find(views, &(&1["name"] == "entries"))
      %{entries | "name" => table, "read_model" => read_model, "fields" => [field]}
    end

    defp started_among(let_out, candidate) do
      [let_out, candidate] =
        for views <- [let_out, candidate], do: %{export_document() | "views" => views}

      EiExport.personal_started(nil, candidate, [let_out])
    end

    defp widening(changes) do
      for view <- changes.views, value <- view.fields, value.widens do
        {view.view, view.change, value.field, value.path, value.change, value.from, value.to}
      end
    end

    test "widens as an exit when it leaves as it is from a view of another name" do
      candidate = export_document() |> member_named() |> under("entries", "entries_2")
      changes = EiExport.changes(export_document(), candidate)

      assert views(changes) == [{"entries_2", "starts"}, {"entries", "stops"}]

      assert widening(changes) == [
               {"entries_2", "starts", "member_id", [], "exit", "pseudonym", "plain"}
             ]

      assert EiExport.personal_started(export_document(), candidate) == ["entries_2.member_id"]
    end

    test "widens as an exit in a new view beside the one that lets it out as a pseudonym" do
      named = export_document() |> member_named() |> under("entries", "entries_2")
      [beside | _others] = named["views"]
      candidate = update_in(export_document(), ["views"], &(&1 ++ [beside]))

      assert EiExport.personal_started(export_document(), candidate) == ["entries_2.member_id"]
    end

    test "widens as an exit in another field, or another member of a field, of its view" do
      id = leaf("string", "id", %{"x-ehos-contract-refers-to" => "member"})

      inside = %{
        "type" => "object",
        "properties" => %{"id" => id},
        "additionalProperties" => false
      }

      for {schema, path} <- [
            {id, []},
            {inside, ["id"]},
            {%{"type" => "array", "items" => inside}, ["id"]}
          ] do
        candidate = add_field(export_document(), "entries", field("author", schema))

        assert widening(EiExport.changes(export_document(), candidate)) == [
                 {"entries", "changes", "author", path, "exit", "pseudonym", "plain"}
               ]
      end
    end

    test "widens where it takes the place of another value, which stops" do
      other = leaf("integer", "integer", %{"x-ehos-contract-refers-to" => "member"})
      candidate = with_field(export_document(), "entries", "entry_id", &%{&1 | "schema" => other})

      assert [%{fields: [stops, exits]}] = EiExport.changes(export_document(), candidate).views
      assert {stops.field, stops.change, stops.widens} == {"entry_id", "stops", false}
      assert {exits.change, exits.from, exits.widens} == {"exit", "pseudonym", true}
      assert exits.elsewhere
    end

    # `from` is the pseudonym, so this tells the approver that the value starts to leave from there.
    test "is said to be of another place where production does not let it out at its own" do
      elsewhere = fn from, to, let_out ->
        for view <- EiExport.changes(from, to, let_out).views,
            value <- view.fields,
            value.widens,
            do: {view.view, value.field, value.elsewhere}
      end

      production = export_document()
      named = member_named(production)
      author = field("author", leaf("string", "id", %{"x-ehos-contract-refers-to" => "member"}))

      assert elsewhere.(production, add_field(named, "entries", author), []) == [
               {"entries", "member_id", false},
               {"entries", "author", true}
             ]

      # From a view of another name, and from its own place, which an earlier deployment let out.
      renamed = under(named, "entries", "entries_2")
      assert elsewhere.(production, renamed, []) == [{"entries_2", "member_id", true}]
      assert elsewhere.(nil, named, [production]) == [{"entries", "member_id", true}]
    end

    # A person of EHOS has a pseudonym that says nothing of the entity's subject.
    test "widens as an identifier of each entity that shares its subject, whosever pseudonym it had" do
      member = %{"name" => "member", "label" => "Member", "person" => true, "subject" => "member"}
      guest = %{member | "name" => "guest", "label" => "Guest"}

      author =
        field("author", leaf("string", "id", %{"x-ehos-contract-refers-to" => "guest"}))

      for whose <- ["member", "ehos.person"] do
        marked = &put_in(&1, ["schema", "x-ehos-pseudonym"], whose)
        alone = with_field(export_document(), "entries", "member_id", marked)
        shared = update_in(alone, ["entities"], &(&1 ++ [guest]))
        candidate = add_field(shared, "entries", author)

        assert [{_view, _starts, "author", [], "exit", "pseudonym", "plain"}] =
                 widening(EiExport.changes(shared, candidate))

        assert EiExport.personal_started(alone, candidate) == []
      end
    end

    test "widens where only its field said whose it was, and where its entity has no subject" do
      person = %{"x-ehos-pseudonym" => "ehos.person", "x-ehos-contract-refers-to" => "account"}

      for {marks, entity} <- [{%{"x-ehos-pseudonym" => "member"}, "member"}, {person, "account"}] do
        owner = field("owner", leaf("string", "id", marks), "pseudonym")
        author = field("author", leaf("string", "id", %{"x-ehos-contract-refers-to" => entity}))
        let_out = [of_table("entries", "entries", owner)]

        assert started_among(let_out, [of_table("notes", "notes", author)]) == ["notes.author"]
      end
    end

    # The pseudonym of a person of EHOS is the same in every application, so it says the most.
    test "is said to have been a person's of EHOS where recipients have that pseudonym of it too" do
      own = field("author", member_id(), "pseudonym")
      person = field("owner", %{member_id() | "x-ehos-pseudonym" => "ehos.person"}, "pseudonym")
      own = of_table("entries", "entries", own)
      person = of_table("owners", "owners", person)
      author = field("author", leaf("string", "id", %{"x-ehos-contract-refers-to" => "member"}))

      # In one document or in two, in either order; and at the place of the other, or elsewhere.
      for let_out <- [[[own, person]], [[person, own]], [[own], [person]], [[person], [own]]],
          table <- ["entries", "others"] do
        let_out = for views <- let_out, do: export_document(%{"views" => views})
        candidate = export_document(%{"views" => [of_table(table, table, author)]})

        assert [%{fields: [exits]}] = EiExport.changes(nil, candidate, let_out).views
        assert {exits.change, exits.widens, exits.elsewhere} == {"exit", true, true}
        assert exits.pseudonym == %{from: "ehos.person", to: nil}
      end

      # By its place alone too, in a read model behind two views.
      contact = fn table, whose ->
        schema = leaf("string", "id", %{"x-ehos-pseudonym" => whose})
        of_table(table, "entries", field("contact", schema, "pseudonym"))
      end

      named = of_table("entries_3", "entries", field("contact", leaf("string", "id")))

      for {first, second} <- [{"untyped:id", "ehos.person"}, {"ehos.person", "untyped:id"}] do
        views = [contact.("entries", first), contact.("entries_2", second)]
        let_out = [export_document(%{"views" => views})]

        assert [%{pseudonym: %{from: "ehos.person"}}] =
                 for(
                   %{view: "entries_3"} = view <-
                     EiExport.changes(nil, export_document(%{"views" => [named]}), let_out).views,
                   value <- view.fields,
                   do: value
                 )
      end
    end

    test "does not widen where production lets it out as it is already, or as a pseudonym elsewhere" do
      author =
        field("author", leaf("string", "id", %{"x-ehos-contract-refers-to" => "member"}))

      production = add_field(export_document(), "entries", author)
      assert EiExport.changes(production, production).views == []

      candidate = add_field(production, "entries", field("editor", member_id(), "pseudonym"))

      assert [%{fields: [%{change: "starts", widens: false}]}] =
               EiExport.changes(production, candidate).views
    end

    test "widens against what production let out before it had no document in force" do
      let_out = [export_document()]
      renamed = export_document() |> member_named() |> under("entries", "entries_2")

      for {candidate, field} <- [
            {member_named(export_document()), "entries.member_id"},
            {renamed, "entries_2.member_id"}
          ] do
        assert EiExport.personal_started(nil, candidate) == []
        assert EiExport.personal_started(nil, candidate, let_out) == [field]
      end

      # Beside production's own document they count too.
      named = member_named(export_document())
      author = field("author", leaf("string", "id", %{"x-ehos-contract-refers-to" => "member"}))
      candidate = add_field(named, "entries", author)
      assert EiExport.personal_started(named, candidate) == []
      assert EiExport.personal_started(named, candidate, let_out) == ["entries.author"]

      # One that refers to no entity is known by its place alone.
      untyped = leaf("string", "id", %{"x-ehos-pseudonym" => "untyped:id"})
      contact = field("contact", untyped, "pseudonym")
      plain = field("contact", leaf("string", "id"))
      let_out = [add_field(export_document(), "entries", contact)]
      candidate = add_field(export_document(), "entries", plain)

      assert EiExport.personal_started(nil, candidate, let_out) == ["entries.contact"]
      renamed = under(candidate, "entries", "entries_2")
      assert EiExport.personal_started(nil, renamed, let_out) == []
    end

    test "widens under another name of the table, also where it refers to no entity" do
      contact = field("contact", untyped_id(), "pseudonym")
      production = add_field(export_document(), "entries", contact)

      candidate =
        export_document()
        |> add_field("entries", field("contact", leaf("string", "id")))
        |> with_view("entries", &%{&1 | "name" => "entries_2"})

      assert widening(EiExport.changes(production, candidate)) == [
               {"entries_2", "starts", "contact", [], "exit", "pseudonym", "plain"}
             ]

      # Another read model of the contract, or one of that name in another contract, is another place.
      for other <- [%{"read_model" => "other"}, %{"contract" => "ledger.other"}] do
        elsewhere = with_view(candidate, "entries_2", &Map.merge(&1, other))
        assert widening(EiExport.changes(production, elsewhere)) == []
      end
    end

    test "does not widen from a read model that let it out as it is, whatever its table is named" do
      let_out = [
        of_table("entries", "entries", field("contact", untyped_id(), "pseudonym")),
        of_table("accounts", "accounts", field("contact", leaf("string", "id")))
      ]

      for table <- ["entries", "accounts", "accounts_2"] do
        candidate = [of_table(table, "accounts", field("contact", leaf("string", "id")))]
        assert started_among(let_out, candidate) == []
      end

      # Nor where its entity has a pseudonym in another view.
      author = field("author", leaf("string", "id", %{"x-ehos-contract-refers-to" => "member"}))

      let_out = [
        of_table("entries", "entries", field("member_id", member_id(), "pseudonym")),
        of_table("accounts", "accounts", author)
      ]

      assert started_among(let_out, [of_table("accounts_2", "accounts", author)]) == []
    end

    test "widens from a read model behind two views when one of them let out a pseudonym" do
      plain = field("contact", leaf("string", "id"))

      let_out = [
        of_table("entries", "entries", field("contact", untyped_id(), "pseudonym")),
        of_table("entries_2", "entries", plain)
      ]

      assert started_among(let_out, [of_table("entries_3", "entries", plain)]) ==
               ["entries_3.contact"]
    end

    # A document of 1 MiB can hold thousands of pseudonyms and of entities of one subject.
    test "is told in a time and memory that follow the size of the documents" do
      numbers = 1..4_000
      member = %{"label" => "Member", "person" => true, "subject" => "member"}
      entities = for n <- numbers, do: Map.put(member, "name", "member_#{n}")

      widest =
        export_document()
        |> update_in(["entities"], &(&1 ++ entities))
        |> with_view("entries", fn view ->
          fields = for n <- numbers, do: field("member_#{n}", member_id(), "pseudonym")
          %{view | "fields" => view["fields"] ++ fields}
        end)

      author =
        field("author", leaf("string", "id", %{"x-ehos-contract-refers-to" => "member_4000"}))

      candidate = add_field(export_document(), "entries", author)

      # 100 MiB: one entry for each pair of the two would take 10 times as much.
      heap = %{size: div(100 * 1_048_576, 8), kill: true, error_logger: false}
      test = self()

      {pid, monitor} =
        :erlang.spawn_opt(
          fn -> send(test, {:widens, EiExport.personal_started(widest, candidate)}) end,
          [:monitor, max_heap_size: heap]
        )

      assert_receive {:DOWN, ^monitor, :process, ^pid, :normal}, 10_000
      assert_received {:widens, ["entries.author"]}
    end

    test "does not widen where production let it out as it is last, at the same place" do
      author =
        field("author", leaf("string", "id", %{"x-ehos-contract-refers-to" => "member"}))

      last = add_field(export_document(), "entries", author)
      changes = EiExport.changes(nil, last, [last])

      assert [%{change: "starts", from: nil, pseudonym: %{from: nil}}] =
               for(
                 view <- changes.views,
                 %{field: "author"} = value <- view.fields,
                 do: value
               )

      refute changes.widens

      # One of the documents that let it out as a pseudonym alone is enough.
      assert EiExport.personal_started(nil, last, [last, export_document()]) == ["entries.author"]

      other = with_view(last, "entries", &%{&1 | "read_model" => "other"})
      assert EiExport.personal_started(nil, other, [last]) == ["entries.author"]

      assert EiExport.personal_started(nil, under(last, "entries", "entries_2"), [last]) ==
               ["entries_2.author"]
    end

    test "widens against each of the documents that production may have let out" do
      paid = %{"name" => "payer", "label" => "Payer", "person" => true, "subject" => "payer"}

      payer =
        field(
          "payer_id",
          leaf("string", "id", %{
            "x-ehos-contract-refers-to" => "payer",
            "x-ehos-pseudonym" => "payer"
          }),
          "pseudonym"
        )

      other =
        export_document()
        |> with_view("entries", &%{&1 | "fields" => [payer]})
        |> update_in(["entities"], &(&1 ++ [paid]))

      named = field("payer_id", leaf("string", "id", %{"x-ehos-contract-refers-to" => "payer"}))
      candidate = export_document() |> member_named() |> add_field("entries", named)

      assert EiExport.personal_started(nil, candidate, [export_document(), other]) ==
               ["entries.member_id", "entries.payer_id"]
    end
  end

  test "an identifier that moves inside its field stops there and starts here, and widens only when personal" do
    pseudonym =
      field("contact", leaf("string", "id", %{"x-ehos-pseudonym" => "untyped:id"}), "pseudonym")

    inside = %{
      "type" => "object",
      "properties" => %{"id" => leaf("string", "id")},
      "additionalProperties" => false
    }

    for personal <- [true, false], read_model <- ["entries", "other"] do
      production = add_field(export_document(), "entries", pseudonym)
      moved = field("contact", inside, "plain", %{"personal_allowed" => personal})

      candidate =
        export_document()
        |> add_field("entries", moved)
        |> with_view("entries", &%{&1 | "read_model" => read_model})

      changes = EiExport.changes(production, candidate)
      assert changes.widens == personal

      assert changes.views
             |> Enum.flat_map(&values/1)
             |> Enum.filter(&(elem(&1, 0) == "contact"))
             |> Enum.sort() == [
               {"contact", [], "stops", "pseudonym", nil},
               {"contact", ["id"], "starts", nil, "plain"}
             ]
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
        assert %{description: %{from: same, to: same}, views: [], widens: false} =
                 EiExport.changes(document, document)

        assert EiExport.personal_started(document, document) == []
      end
    end

    property "what starts one way stops the other, a view, or a value that no way back leaves as it is" do
      check all from <- document(), to <- document() do
        forward = EiExport.changes(from, to)
        back = EiExport.changes(to, from)
        exits = places(forward, "exit") ++ places(back, "exit")

        assert places(forward, "starts") -- exits == places(back, "stops") -- exits
        assert places(forward, "stops") -- exits == places(back, "starts") -- exits
      end
    end

    property "a value that production lets out as a pseudonym never goes plain without widening" do
      check all from <- document(), to <- document() do
        plain = MapSet.new(leaving(to, "plain"))
        went_plain = Enum.filter(leaving(from, "pseudonym"), &(&1 in plain))

        widening =
          for view <- EiExport.changes(from, to).views,
              value <- view.fields,
              value.widens,
              do: {view.view, value.field, value.path}

        assert went_plain -- widening == []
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

  # The place of each value that leaves of `document` with `exit`.
  defp leaving(document, exit) do
    for view <- EiExport.changes(nil, document).views,
        value <- view.fields,
        value.to == exit,
        do: {view.view, value.field, value.path}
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

  # The fixture's document, each view exportable or not, read as documents or not and of either of
  # two read models, each field kept or not, with either exit, either personal mark and either of
  # two contract types, and an identifier with no referent on any field, plain or not.
  defp document do
    gen all views <- fixed_list(Enum.map(export_document()["views"], &view/1)),
            ids <- list_of(untyped_id(views), max_length: 3) do
      export_document(%{"views" => views, "untyped_ids" => ids})
    end
  end

  defp view(view) do
    gen all exportable <- boolean(),
            document <- boolean(),
            read_model <- member_of([view["read_model"], "other"]),
            fields <- fixed_list(Enum.map(view["fields"] ++ [email()], &maybe_field/1)) do
      Map.merge(view, %{
        "exportable" => exportable,
        "document" => document,
        "read_model" => read_model,
        "fields" => Enum.reject(fields, &is_nil/1)
      })
    end
  end

  defp maybe_field(field) do
    gen all kept <- boolean(),
            exit <- member_of(["plain", "pseudonym"]),
            personal <- boolean(),
            retyped <- boolean() do
      if kept,
        do: %{
          field
          | "exit" => exit,
            "personal_allowed" => personal,
            "schema" => field["schema"] |> marked(exit) |> typed(retyped)
        }
    end
  end

  # A leaf of another contract type is another value under the field's name.
  defp typed(%{"x-ehos-contract-type" => _type} = leaf, true),
    do: %{leaf | "x-ehos-contract-type" => "decimal"}

  defp typed(schema, _retyped), do: schema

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
