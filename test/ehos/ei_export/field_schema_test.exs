defmodule Ehos.EiExport.FieldSchemaTest do
  # D-EI: a field's schema leaves no place an identifier could leave by that no marker reaches:
  # EHOS's meta-schema is an allow-list, and what it cannot state is checked beside it.
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Ehos.EiExportFixtures

  alias Ehos.Applications.EhosYaml.Schema
  alias Ehos.EiExport.FieldSchema

  @moduletag evidence: "D-EI"

  @referents %{
    entities: MapSet.new(["member", "account"]),
    persons: MapSet.new(["member"]),
    units: MapSet.new([{["batch"], "batch"}]),
    untyped: MapSet.new([["seen", "scan"]])
  }

  # Every keyword of the JSON Schema 2020-12 vocabularies that the meta-schema does not list,
  # each with a value it could hold.
  @refused [
    {"$id", "urn:example:field"},
    {"$schema", "https://json-schema.org/draft/2020-12/schema"},
    {"$ref", "#"},
    {"$anchor", "field"},
    {"$dynamicRef", "#field"},
    {"$dynamicAnchor", "field"},
    {"$vocabulary", %{}},
    {"$comment", "a comment"},
    {"$defs", %{}},
    {"prefixItems", [%{"type" => "string"}]},
    {"contains", %{"type" => "string"}},
    {"patternProperties", %{"^a" => %{"type" => "string"}}},
    {"dependentSchemas", %{}},
    {"propertyNames", %{"type" => "string"}},
    {"if", %{"type" => "string"}},
    {"then", %{"type" => "string"}},
    {"else", %{"type" => "string"}},
    {"allOf", [%{"type" => "string"}]},
    {"anyOf", [%{"type" => "string"}]},
    {"oneOf", [%{"type" => "string"}]},
    {"not", %{"type" => "integer"}},
    {"unevaluatedItems", false},
    {"unevaluatedProperties", false},
    {"multipleOf", 2},
    {"uniqueItems", true},
    {"maxContains", 1},
    {"minContains", 1},
    {"maxProperties", 1},
    {"minProperties", 1},
    {"dependentRequired", %{}},
    {"title", "A title"},
    {"description", "A description"},
    {"default", "a"},
    {"deprecated", true},
    {"readOnly", true},
    {"writeOnly", true},
    {"examples", ["a"]},
    {"contentEncoding", "base64"},
    {"contentMediaType", "text/plain"},
    {"contentSchema", %{"type" => "string"}}
  ]

  # The keywords the meta-schema lists, each with a value it accepts on a string leaf, or on an
  # array or an object for the keywords of those.
  @allowed [
    {"enum", ["a", nil]},
    {"const", "a"},
    {"format", "date"},
    {"pattern", "^a"},
    {"minLength", 1},
    {"maxLength", 2},
    {"minimum", 0},
    {"maximum", 9},
    {"exclusiveMinimum", 0},
    {"exclusiveMaximum", 9},
    {"x-ehos-contract-enum-labels", %{"a" => "A"}},
    {"x-ehos-contract-refers-to", "account"}
  ]

  defp reasons(schema, exit \\ "plain"),
    do: FieldSchema.reasons(field("value", schema, exit), @referents, [], 50)

  defp string_leaf, do: leaf("string", "string")

  defp object(properties),
    do: %{
      "type" => "object",
      "properties" => properties,
      "required" => Map.keys(properties),
      "additionalProperties" => false
    }

  test "accepts a scalar, a nullable scalar, a closed object and a list of them" do
    assert reasons(string_leaf()) == []
    assert reasons(leaf(["integer", "null"], "integer")) == []
    assert reasons(object(%{"a" => string_leaf()})) == []

    assert reasons(
             %{"type" => ["array", "null"], "items" => object(%{"a" => member_id()})},
             "pseudonym"
           ) ==
             []
  end

  test "accepts each keyword the meta-schema lists" do
    for {keyword, value} <- @allowed do
      assert {keyword, reasons(Map.put(string_leaf(), keyword, value))} == {keyword, []}
    end

    assert reasons(%{
             "type" => "array",
             "items" => string_leaf(),
             "minItems" => 1,
             "maxItems" => 3
           }) ==
             []
  end

  test "refuses every other keyword of JSON Schema 2020-12, on a leaf and on an object" do
    for {keyword, value} <- @refused do
      assert {^keyword, [_ | _]} = {keyword, reasons(Map.put(string_leaf(), keyword, value))}

      assert {^keyword, [_ | _]} =
               {keyword, reasons(Map.put(object(%{"a" => string_leaf()}), keyword, value))}
    end
  end

  test "refuses a schema that is true or empty, and an items or additionalProperties that is not one" do
    assert [_ | _] = reasons(%{})
    assert reasons(true) == [{["schema"], "must be a mapping of keys to values"}]
    assert [_ | _] = reasons(%{"type" => "array", "items" => true})

    assert [_ | _] =
             reasons(%{
               object(%{"a" => string_leaf()})
               | "additionalProperties" => %{"type" => "string"}
             })

    assert [_ | _] = reasons(%{object(%{"a" => string_leaf()}) | "additionalProperties" => true})
  end

  test "refuses an object that is not closed or names no properties, and an array without items" do
    assert reasons(Map.delete(object(%{"a" => string_leaf()}), "additionalProperties")) == [
             {["schema"], "is an object without additionalProperties: false; it must be closed"}
           ]

    # A list of empty objects still tells how many there are, and names no place that says so.
    unnamed = "is an object that names no properties; each place of a value is named"
    empty = object(%{})

    assert reasons(Map.delete(empty, "properties")) == [{["schema"], unnamed}]
    assert reasons(empty) == [{["schema"], unnamed}]
    assert reasons(%{"type" => "array", "items" => empty}) == [{["schema", "items"], unnamed}]

    assert reasons(%{"type" => "array"}) == [
             {["schema"], "is an array without items; each place of a value is named"}
           ]
  end

  test "refuses a leaf without a contract type, and a container with one" do
    assert reasons(%{"type" => "string"}) == [
             {["schema"], "is a leaf without x-ehos-contract-type"}
           ]

    assert reasons(Map.put(object(%{"a" => string_leaf()}), "x-ehos-contract-type", "id")) == [
             {["schema", "x-ehos-contract-type"], "sits on a object; only a leaf carries it"}
           ]
  end

  test "refuses a marker that is not on a string or an integer, or not a subject" do
    assert reasons(leaf("boolean", "boolean", %{"x-ehos-pseudonym" => "member"}), "pseudonym") ==
             [
               {["schema", "x-ehos-pseudonym"],
                "sits on a boolean; only a string or an integer is"}
             ]

    assert [{["schema", "x-ehos-pseudonym"], _} | _] =
             reasons(Map.put(member_id(), "x-ehos-pseudonym", "Member"), "pseudonym")

    assert reasons(Map.put(member_id(), "x-ehos-pseudonym", "untyped:id"), "pseudonym") == []
    assert reasons(Map.put(member_id(), "x-ehos-pseudonym", "ehos.person"), "pseudonym") == []
  end

  test "takes the mark of free text on a string leaf with no marker alone" do
    assert reasons(Map.put(string_leaf(), "x-ehos-contract-text", true)) == []

    assert reasons(leaf("integer", "integer", %{"x-ehos-contract-text" => true})) == [
             {["schema", "x-ehos-contract-text"], "sits on a integer; only a string is free text"}
           ]

    assert reasons(Map.put(member_id(), "x-ehos-contract-text", true), "pseudonym") == [
             {["schema", "x-ehos-contract-text"],
              "sits on a leaf that leaves as a pseudonym; free text leaves as it is"}
           ]

    assert reasons(Map.put(object(%{"a" => string_leaf()}), "x-ehos-contract-text", true)) == [
             {["schema", "x-ehos-contract-text"], "sits on a object; only a leaf carries it"}
           ]

    assert [{["schema", "x-ehos-contract-text"], _}] =
             reasons(Map.put(string_leaf(), "x-ehos-contract-text", false))
  end

  test "takes the unit of a value on a leaf alone, as a name" do
    amount = leaf("integer", "integer", %{"x-ehos-contract-unit" => "cents"})
    assert reasons(amount) == []
    assert reasons(object(%{"net" => amount})) == []

    assert reasons(Map.put(object(%{"net" => amount}), "x-ehos-contract-unit", "cents")) == [
             {["schema", "x-ehos-contract-unit"], "sits on a object; only a leaf carries it"}
           ]

    assert reasons(%{"type" => "array", "items" => amount, "x-ehos-contract-unit" => "cents"}) ==
             [{["schema", "x-ehos-contract-unit"], "sits on a array; only a leaf carries it"}]

    for unit <- ["PLN", "per hour", "", 100, nil] do
      assert [{["schema", "x-ehos-contract-unit"], _}] =
               reasons(%{amount | "x-ehos-contract-unit" => unit}),
             inspect(unit)
    end
  end

  test "reads one day or one instant as a date, and nothing else" do
    date = leaf("string", "date", %{"format" => "date"})
    instant = leaf("string", "timestamp", %{"format" => "date-time"})

    for schema <- [date, instant, %{date | "type" => ["string", "null"]}],
        do: assert(FieldSchema.date?(schema), inspect(schema))

    for schema <- [
          Map.delete(date, "format"),
          %{date | "format" => "date-time"},
          %{instant | "format" => "date"},
          leaf("string", "string", %{"format" => "date"}),
          leaf("integer", "date", %{"format" => "date"}),
          Map.put(date, "enum", ["2027-01-08"]),
          Map.put(date, "x-ehos-contract-refers-to", "day"),
          %{"type" => "array", "items" => date},
          object(%{"on" => date})
        ],
        do: refute(FieldSchema.date?(schema), inspect(schema))
  end

  test "refuses a leaf that refers to a person and carries no marker, at any depth" do
    unmarked = Map.delete(member_id(), "x-ehos-pseudonym")

    assert reasons(%{"type" => "array", "items" => object(%{"who" => unmarked})}) == [
             {["schema", "items", "properties", "who"],
              "refers to member, a person, and carries no x-ehos-pseudonym"}
           ]
  end

  test "refuses an unmarked leaf that refers to no entity, or to a unit not listed at its place" do
    refers_to = fn name -> leaf("string", "id", %{"x-ehos-contract-refers-to" => name}) end

    assert reasons(refers_to.("account")) == []
    assert reasons(object(%{"batch" => refers_to.("batch")})) == []

    assert reasons(object(%{"batch" => %{"type" => "array", "items" => refers_to.("batch")}})) ==
             []

    for {schema, name, place} <- [
          {refers_to.("patient"), "patient", []},
          {refers_to.("batch"), "batch", []},
          {object(%{"parent" => refers_to.("batch")}), "batch", ["properties", "parent"]},
          {object(%{"batch" => refers_to.("patient")}), "patient", ["properties", "batch"]}
        ] do
      assert reasons(schema) == [
               {["schema" | place],
                "refers to #{name}, which is no entity of the document and no unit its unit_ids " <>
                  "lists there, and carries no x-ehos-pseudonym"}
             ]
    end

    # As a pseudonym it says nothing of what it refers to.
    marked = Map.put(refers_to.("patient"), "x-ehos-pseudonym", "patient")
    assert reasons(marked, "pseudonym") == []
  end

  test "refuses an unmarked identifier that refers to nothing, unless it is listed as plain at its place" do
    id = leaf("string", "id")
    seen = fn name -> %{"type" => "array", "items" => object(%{name => id})} end

    assert reasons(object(%{"seen" => seen.("scan")})) == []
    assert reasons(Map.put(id, "x-ehos-pseudonym", "untyped:id"), "pseudonym") == []
    # What is no identifier needs no entry.
    assert reasons(string_leaf()) == []

    for {schema, place} <- [
          {id, []},
          {object(%{"seen" => seen.("card")}),
           ["properties", "seen", "items", "properties", "card"]}
        ] do
      assert reasons(schema) == [
               {["schema" | place],
                "is an identifier that refers to nothing and carries no x-ehos-pseudonym, and " <>
                  "untyped_ids does not list it as leaving plain"}
             ]
    end
  end

  test "refuses an exit that does not agree with the leaves' markers" do
    assert reasons(member_id(), "plain") == [
             {["exit"], "is plain, and a leaf of the schema carries x-ehos-pseudonym"}
           ]

    assert reasons(string_leaf(), "pseudonym") == [
             {["exit"], "is pseudonym, and no leaf of the schema carries x-ehos-pseudonym"}
           ]
  end

  property "every schema of the allowed grammar is accepted, and each place of its values is named" do
    check all schema <- schema_node(3), value <- value(schema), max_runs: 200 do
      exit = if FieldSchema.marked?(schema), do: "pseudonym", else: "plain"

      assert reasons(schema, exit) == []
      assert {:ok, _valid} = valid(value, schema)

      # Each scalar of the value is at a place the schema names, so a walk by the schema, as the
      # role's, reaches it; each id is at a leaf that carries a marker.
      reached = reached(value, schema)
      assert length(reached) == scalars(value)

      assert Enum.all?(reached, fn {scalar, leaf} ->
               not id?(scalar) or Map.has_key?(leaf, "x-ehos-pseudonym")
             end)

      # And no place it does not name can hold one.
      if is_map(value),
        do: assert({:error, _} = valid(Map.put(value, "zz_extra", "ID-1"), schema))
    end
  end

  defp valid(value, schema),
    do: Schema.validate(value, Schema.build!(schema), schema, %{})

  defp schema_node(0), do: leaf_node()

  defp schema_node(depth) do
    one_of([
      leaf_node(),
      map(schema_node(depth - 1), &%{"type" => "array", "items" => &1}),
      map(
        uniq_list_of({name(), schema_node(depth - 1)},
          min_length: 1,
          max_length: 3,
          uniq_fun: &elem(&1, 0)
        ),
        &object(Map.new(&1))
      )
    ])
  end

  defp leaf_node do
    member_of([
      member_id(),
      leaf("integer", "id", %{"x-ehos-pseudonym" => "untyped:id"}),
      leaf("string", "string", %{"maxLength" => 8}),
      leaf("integer", "integer", %{"minimum" => 0}),
      leaf("integer", "integer", %{"x-ehos-contract-unit" => "cents"}),
      leaf("boolean", "boolean"),
      leaf("string", "enum", %{"enum" => ["a", "b"]})
    ])
  end

  defp name, do: string(?a..?z, min_length: 1, max_length: 6)

  defp value(%{"type" => "array", "items" => items}), do: list_of(value(items), max_length: 3)

  defp value(%{"type" => "object", "properties" => properties}),
    do: fixed_map(Map.new(properties, fn {key, schema} -> {key, value(schema)} end))

  defp value(%{"type" => "string", "x-ehos-pseudonym" => _}),
    do: map(positive_integer(), &"ID-#{&1}")

  defp value(%{"type" => "string", "enum" => members}), do: member_of(members)
  defp value(%{"type" => "string"}), do: string(:alphanumeric, max_length: 8)
  defp value(%{"type" => "integer"}), do: integer(0..1_000)
  defp value(%{"type" => "boolean"}), do: boolean()

  defp reached(value, %{"type" => "array", "items" => items}),
    do: Enum.flat_map(value, &reached(&1, items))

  defp reached(value, %{"type" => "object", "properties" => properties}),
    do: Enum.flat_map(value, fn {key, inner} -> reached(inner, Map.fetch!(properties, key)) end)

  defp reached(scalar, leaf), do: [{scalar, leaf}]

  defp scalars(value) when is_list(value), do: value |> Enum.map(&scalars/1) |> Enum.sum()
  defp scalars(value) when is_map(value), do: value |> Map.values() |> scalars()
  defp scalars(_scalar), do: 1

  defp id?(scalar), do: is_binary(scalar) and String.starts_with?(scalar, "ID-")
end
