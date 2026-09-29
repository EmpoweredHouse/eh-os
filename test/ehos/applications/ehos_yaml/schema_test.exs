defmodule Ehos.Applications.EhosYaml.SchemaTest do
  use ExUnit.Case, async: true

  alias Ehos.Applications.EhosYaml.Schema

  @moduletag evidence: "D-51"

  # Every kind of reason a version's schema can give, whether or not ehos.yaml/v1 uses it, said
  # without quoting JSV.
  @schema %{
    "$schema" => "https://json-schema.org/draft/2020-12/schema",
    "title" => "example/v1",
    "type" => "object",
    "additionalProperties" => false,
    "required" => ["name"],
    "properties" => %{
      "name" => %{"type" => "string", "minLength" => 2, "maxLength" => 4, "pattern" => "^[a-z]+$"},
      "count" => %{"type" => "integer", "minimum" => 1, "maximum" => 3},
      "kind" => %{"enum" => ["a", "b"]},
      "fixed" => %{"const" => "yes"},
      "flag" => %{"type" => "boolean"},
      "tags" => %{
        "type" => "array",
        "minItems" => 1,
        "maxItems" => 2,
        "items" => %{"type" => "string"}
      },
      "inner" => %{"type" => "object", "properties" => %{"one" => %{"type" => "string"}}},
      "unique" => %{"type" => "array", "uniqueItems" => true}
    }
  }

  setup_all do
    %{root: Schema.build!(@schema)}
  end

  defp reasons(data, root, words \\ %{}) do
    assert {:error, reasons} = Schema.validate(data, root, @schema, words)
    reasons |> Enum.map(&{&1.path, &1.message}) |> Enum.sort()
  end

  test "a valid document is returned as JSV read it", %{root: root} do
    assert Schema.validate(%{"name" => "ab"}, root, @schema, %{}) == {:ok, %{"name" => "ab"}}
  end

  test "each reason is at the path of its value, in EHOS's words", %{root: root} do
    data = %{
      "name" => "A",
      "count" => 9,
      "kind" => "c",
      "fixed" => "no",
      "flag" => "true",
      "tags" => [],
      "inner" => %{"one" => 1},
      "extra" => 1
    }

    assert reasons(data, root) == [
             {["count"], "must be at most 3"},
             {["extra"], "is not a field of example/v1"},
             {["fixed"], "must be yes"},
             {["flag"], "must be true or false"},
             {["inner", "one"], "must be a string"},
             {["kind"], "must be a or b"},
             {["name"], "must be at least 2 characters long"},
             {["name"], "must match ^[a-z]+$"},
             {["tags"], "must list at least 1"}
           ]
  end

  test "the other bounds, and the other types", %{root: root} do
    data = %{
      "name" => "abcde",
      "count" => 0,
      "tags" => ["a", "b", "c"],
      "inner" => [],
      "kind" => nil
    }

    assert reasons(data, root) == [
             {["count"], "must be at least 1"},
             {["inner"], "must be a mapping of keys to values"},
             {["kind"], "must be a or b"},
             {["name"], "must be at most 4 characters long"},
             {["tags"], "must list at most 2"}
           ]

    assert reasons(%{"name" => "ab", "tags" => "a"}, root) == [{["tags"], "must be a list"}]
    assert reasons(%{"name" => "ab", "count" => "1"}, root) == [{["count"], "must be an integer"}]
    assert reasons(%{"name" => 1.5}, root) == [{["name"], "must be a string"}]
  end

  test "each missing key is reported where it should be", %{root: root} do
    assert reasons(%{}, root) == [{["name"], "is required"}]
  end

  test "a kind with no words of EHOS's keeps JSV's", %{root: root} do
    assert [{["unique"], message}] = reasons(%{"name" => "ab", "unique" => [1, 1]}, root)
    assert message =~ "unique"
  end

  test "a version's own words for a place in its schema replace the kind's", %{root: root} do
    words = %{"#/properties/count" => "must be a small number"}

    assert reasons(%{"name" => "ab", "count" => 9}, root, words) == [
             {["count"], "must be a small number"}
           ]

    assert reasons(%{"name" => "ab", "count" => "9"}, root, words) == [
             {["count"], "must be an integer"}
           ]
  end
end
