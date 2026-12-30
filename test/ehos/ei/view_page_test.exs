defmodule Ehos.Ei.ViewPageTest do
  # What the role makes of a page of rows the application answered: the checks of a read, of the
  # view's fields and of each value, and the pseudonyms, on a synthetic view (`Ehos.Ei.ViewsFixtures`).
  use ExUnit.Case, async: true

  alias Ehos.Ei.{Bounded, ViewPage}
  alias Ehos.Ei.ViewsFixtures

  @whole %{
    first: true,
    changes: false,
    read_at: nil,
    environment: "production",
    application: "paper-mill",
    recipient: ViewsFixtures.recipient(),
    generation: 1,
    master: ViewsFixtures.master()
  }
  @changes %{@whole | changes: true}
  @read_at "2026-12-22T02:00:03.902114Z"

  setup do
    {:ok, entry} =
      ViewPage.entry(ViewsFixtures.entry(), ViewsFixtures.dropped(), ViewsFixtures.format())

    %{entry: entry}
  end

  test "gives each row without its dropped field, a pseudonym in place of each marked leaf, and its key from them",
       c do
    page =
      ViewsFixtures.page([ViewsFixtures.row(1), ViewsFixtures.row(2)], %{"next" => "app-cursor"})

    assert ViewPage.page(c.entry, @whole, page) ==
             {:ok,
              %{
                rows: [ViewsFixtures.answered(1), ViewsFixtures.answered(2)],
                removed: [],
                read_at: @read_at,
                next: "app-cursor"
              }}
  end

  test "gives a removed key the pseudonym its row's key had, and takes changed rows and removed keys in one page",
       c do
    page = ViewsFixtures.page([ViewsFixtures.row(1)], %{"removed" => [[2]]})

    assert {:ok, %{rows: [row], removed: [removed], read_at: @read_at}} =
             ViewPage.page(c.entry, @changes, page)

    assert row == ViewsFixtures.answered(1)
    assert removed == ViewsFixtures.answered(2).key
  end

  test "a pseudonym differs between recipients and generations, and one EHOS person is one pseudonym in every application",
       c do
    page = ViewsFixtures.page([ViewsFixtures.row(1)])

    {:ok, %{rows: [first]}} = ViewPage.page(c.entry, @whole, page)

    {:ok, %{rows: [renewed]}} =
      ViewPage.page(c.entry, %{@whole | generation: 2}, page)

    {:ok, %{rows: [other]}} =
      ViewPage.page(
        c.entry,
        %{@whole | recipient: "7c1d2e3f-4a5b-4c6d-8e9f-0a1b2c3d4e5f"},
        page
      )

    {:ok, %{rows: [elsewhere]}} =
      ViewPage.page(c.entry, %{@whole | application: "billing"}, page)

    assert renewed == ViewsFixtures.answered(1, 2)
    assert first.key != other.key
    assert first.values["planner_id"] != other.values["planner_id"]
    assert elsewhere.values["planner_id"] == first.values["planner_id"]
    assert elsewhere.key != first.key
  end

  test "an integer id leaves as a pseudonym string, the same in the key and in the values", c do
    {:ok, %{rows: [row]}} =
      ViewPage.page(
        c.entry,
        @whole,
        ViewsFixtures.page([ViewsFixtures.row(42)])
      )

    assert [line] = row.key
    assert line == row.values["line_id"]
    assert line =~ ~r/\Ap1_[A-Za-z0-9_-]{22}\z/
  end

  test "a null in place of an id stays null", c do
    row = put_in(ViewsFixtures.row(1), ["values", "planner_id"], nil)

    {:ok, %{rows: [answered]}} =
      ViewPage.page(c.entry, @whole, ViewsFixtures.page([row]))

    assert answered.values["planner_id"] == nil
  end

  test "reads by changes and whole reads by their dates and their removed keys", c do
    later = %{@whole | first: false, read_at: @read_at}

    for {read, members, answer} <- [
          {@whole, %{"read_at" => nil}, {:ok, nil}},
          {@whole, %{}, {:ok, @read_at}},
          {Map.delete(@whole, :unused), %{"removed" => nil}, {:ok, @read_at}},
          {@changes, %{"read_at" => nil}, {:error, :unknown_since}},
          {later, %{}, {:ok, @read_at}},
          {%{later | read_at: nil}, %{"read_at" => nil}, {:ok, nil}},
          {%{later | changes: true}, %{}, {:ok, @read_at}}
        ] do
      page = Map.merge(ViewsFixtures.page([ViewsFixtures.row(1)]), members)

      assert (case ViewPage.page(c.entry, read, page) do
                {:ok, answered} -> {:ok, answered.read_at}
                refused -> refused
              end) == answer,
             inspect({read, members})
    end

    no_removed = Map.delete(ViewsFixtures.page([ViewsFixtures.row(1)]), "removed")

    assert {:ok, %{removed: []}} = ViewPage.page(c.entry, @whole, no_removed)
  end

  test "withholds a page that breaks a rule of its read", c do
    later = %{@whole | first: false, read_at: @read_at}

    for {read, members, why} <- [
          {@changes, %{"removed" => nil}, "a page of a read by changes has no removed"},
          {%{later | changes: true}, %{"read_at" => nil},
           "a later page has another read_at than the first page"},
          {%{later | changes: true}, %{"read_at" => "2026-12-22T02:00:04Z"},
           "a later page has another read_at than the first page"},
          {later, %{"read_at" => nil}, "a later page has another read_at than the first page"},
          {@whole, %{"removed" => [[2]]}, "a page of a whole read has removed keys"},
          {@whole, %{"read_at" => "yesterday"}, "read_at is not an RFC 3339 instant"},
          {@whole, %{"read_at" => 7}, "read_at is not a date"}
        ] do
      page = Map.merge(ViewsFixtures.page([ViewsFixtures.row(1)]), members)

      assert ViewPage.page(c.entry, read, page) ==
               {:error, {:invalid_value, why}},
             why
    end

    no_removed = Map.delete(ViewsFixtures.page([ViewsFixtures.row(1)]), "removed")

    assert ViewPage.page(c.entry, @changes, no_removed) ==
             {:error, {:invalid_value, "a page of a read by changes has no removed"}}
  end

  test "a page of another format is a format changed", c do
    page = ViewsFixtures.page([ViewsFixtures.row(1)], %{"format" => "sha256:another"})
    assert ViewPage.page(c.entry, @whole, page) == {:error, :format_changed}
  end

  test "withholds the whole page for one row the view does not allow", c do
    row = ViewsFixtures.row(1)

    for {bad, why} <- [
          {put_in(row, ["values", "rolls"], -1),
           "a value of the field rolls is not valid against its schema"},
          {put_in(row, ["values", "due_on"], "2027-13-01"),
           "a value of the field due_on is not valid against its schema"},
          {%{put_in(row, ["values", "line_id"], "1") | "key" => ["1"]},
           "a value of the field line_id is not valid against its schema"},
          {%{row | "key" => ["1"]}, "a row's key is not the values of its key fields"},
          {%{row | "key" => [1, 2]}, "a row's key is not the values of its key fields"},
          {put_in(row, ["values", "parameters", "extra"], 1),
           "a value of the field parameters is not valid against its schema"},
          {put_in(row, ["values", "machines"], [7]),
           "a value of the field machines is not valid against its schema"},
          {put_in(row, ["values", "shift"], "night"),
           "a row has 1 field that the view does not export: shift"},
          {update_in(row, ["values"], &Map.drop(&1, ["rolls", "due_on"])),
           "a row does not have 2 fields of the view: due_on, rolls"},
          {%{"key" => [1]}, "a row is not a key and its values"}
        ] do
      page = ViewsFixtures.page([ViewsFixtures.row(2), bad])

      assert ViewPage.page(c.entry, @whole, page) ==
               {:error, {:invalid_value, why}},
             why
    end
  end

  test "withholds the whole page for one removed key the view does not allow", c do
    for {removed, why} <- [
          {[["1"]], "a value of the field line_id is not valid against its schema"},
          {[[1, 2]], "a removed key does not have one part for each key field"},
          {[1], "a removed key is not a list"}
        ] do
      page = ViewsFixtures.page([], %{"removed" => [[3] | removed]})

      assert ViewPage.page(c.entry, @changes, page) ==
               {:error, {:invalid_value, why}},
             why
    end
  end

  test "withholds an answer that is not a page of rows", c do
    for answer <- [[], %{"rows" => []}, Map.delete(ViewsFixtures.page([]), "next"), "page"] do
      assert ViewPage.page(c.entry, @whole, answer) ==
               {:error,
                {:invalid_value, "the answer is not a page of rows with a format and a next"}}
    end
  end

  test "withholds a page whose marked leaf holds neither a string nor an integer" do
    view =
      put_in(ViewsFixtures.entry(), ["fields", Access.at(0), "schema", "type"], [
        "integer",
        "number"
      ])

    {:ok, entry} = ViewPage.entry(view, ViewsFixtures.dropped(), ViewsFixtures.format())
    row = %{ViewsFixtures.row(1) | "key" => [1.5]} |> put_in(["values", "line_id"], 1.5)

    assert ViewPage.page(entry, @whole, ViewsFixtures.page([row])) ==
             {:error, {:invalid_value, "the page could not be checked (ArgumentError)"}}
  end

  # The reason of a withheld page is logged, and the application names its fields as it likes.
  test "names at most 5 unknown fields of a row, and none that is not a field's name", c do
    with_fields = fn names ->
      row =
        update_in(
          ViewsFixtures.row(1),
          ["values"],
          &Map.merge(&1, Map.new(names, fn n -> {n, 1} end))
        )

      ViewPage.page(c.entry, @whole, ViewsFixtures.page([row]))
    end

    many = for n <- 1..10_000, do: "field_#{String.pad_leading("#{n}", 5, "0")}"

    assert with_fields.(["person@example.com" | many]) ==
             {:error,
              {:invalid_value,
               "a row has 10001 fields that the view does not export, among them " <>
                 "field_00001, field_00002, field_00003, field_00004, field_00005"}}

    assert with_fields.(["person@example.com"]) ==
             {:error, {:invalid_value, "a row has 1 field that the view does not export"}}
  end

  test "checks a page of 1,000 rows well within the role's limits", c do
    page = ViewsFixtures.page(Enum.map(1..1_000, &ViewsFixtures.row/1))

    {time, {:ok, %{rows: rows}}} =
      :timer.tc(Bounded, :run, [fn -> ViewPage.page(c.entry, @whole, page) end, Bounded.limits()])

    assert length(rows) == 1_000
    assert time < 2_500_000
  end

  test "refuses an entry it cannot read with, and says why" do
    view = ViewsFixtures.entry()
    oneof = %{"oneOf" => [%{"type" => "string", "x-ehos-pseudonym" => "machine"}]}

    for {entry, why} <- [
          {Map.delete(view, "key"), "the view has no key or no fields"},
          {%{view | "fields" => []}, "the view has no key or no fields"},
          {%{view | "key" => ["note"]},
           ~s(the key names ["note"], which are not fields of the view)},
          {put_in(view, ["fields", Access.at(4), "schema"], oneof),
           "the schema of field machines has a marker that is not on a leaf"},
          {put_in(view, ["fields", Access.at(2), "schema", "format"], "uuid"),
           "the schema of field due_on cannot be built"},
          {put_in(view, ["fields", Access.at(2)], %{"name" => "due_on"}),
           "a field has no name or no schema"}
        ] do
      assert ViewPage.entry(entry, [], ViewsFixtures.format()) == {:error, why}, why
    end
  end
end
