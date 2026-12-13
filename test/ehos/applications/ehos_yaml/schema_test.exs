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
      "unique" => %{"type" => "array", "uniqueItems" => true},
      "even" => %{"type" => "integer", "multipleOf" => 2},
      "word" => %{"$ref" => "#/$defs/word"},
      "app" => %{"type" => "string", "maxLength" => 3, "not" => %{"const" => "ehos"}},
      "id" => %{
        "type" => "string",
        "not" => %{"anyOf" => [%{"pattern" => "^v[0-9]"}, %{"enum" => ["x", "y"]}]}
      },
      "odd" => %{"not" => %{"type" => "integer"}},
      "short" => %{"not" => %{"pattern" => "^x", "maxLength" => 2}},
      "not" => %{"type" => "string", "pattern" => "^[a-z]+$"},
      "properties" => %{
        "type" => "object",
        "properties" => %{
          "properties" => %{
            "type" => "string",
            "pattern" => "^[a-z]+$",
            "not" => %{"const" => "X"}
          }
        }
      }
    },
    "$defs" => %{
      "word" => %{
        "type" => "string",
        "pattern" => "^[a-z][a-z0-9_]*$",
        "not" => %{"pattern" => "[^a-z0-9_]"}
      }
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
    assert [{["even"], message}] = reasons(%{"name" => "ab", "even" => 3}, root)
    assert message =~ "multiple"

    # A forbidden schema of a rule EHOS does not say, or of more than one rule.
    not_said = "value must not validate the schema given in 'not'"
    assert reasons(%{"name" => "ab", "odd" => 1}, root) == [{["odd"], not_said}]
    assert reasons(%{"name" => "ab", "short" => "xy"}, root) == [{["short"], not_said}]
  end

  test "a list that repeats a value is told so, without each pair", %{root: root} do
    assert reasons(%{"name" => "ab", "unique" => List.duplicate(1, 100)}, root) == [
             {["unique"], "must not list one value twice"}
           ]
  end

  # #2248: JSV reports a schema's every failure at its `not` when the `not` fails as well.
  test "a value refused by a schema and its `not` is told both rules", %{root: root} do
    assert reasons(%{"name" => "ab", "word" => "A"}, root) == [
             {["word"], "must match ^[a-z][a-z0-9_]*$"},
             {["word"], "must not match [^a-z0-9_]"}
           ]

    assert reasons(%{"name" => "ab", "app" => "ehos"}, root) == [
             {["app"], "must be at most 3 characters long"},
             {["app"], "must not be ehos"}
           ]

    assert reasons(%{"name" => "ab", "id" => "x"}, root) == [
             {["id"], "must not match ^v[0-9], or be x or y"}
           ]
  end

  test "a property named as a keyword is told its own rule", %{root: root} do
    assert reasons(%{"name" => "ab", "not" => "A"}, root) == [{["not"], "must match ^[a-z]+$"}]

    # JSV reports the pattern's failure at the `not` of a property named `properties`.
    upper = %{"name" => "ab", "properties" => %{"properties" => "X"}}

    assert reasons(upper, root) == [
             {["properties", "properties"], "must match ^[a-z]+$"},
             {["properties", "properties"], "must not be X"}
           ]

    words = %{"#/properties/properties/properties/properties/not" => "is taken"}

    assert reasons(upper, root, words) == [
             {["properties", "properties"], "is taken"},
             {["properties", "properties"], "must match ^[a-z]+$"}
           ]
  end

  test "a version's own words for a `not` are said for the `not` alone", %{root: root} do
    words = %{"#/properties/app/not" => "is the platform's own namespace"}

    assert reasons(%{"name" => "ab", "app" => "ehos"}, root, words) == [
             {["app"], "is the platform's own namespace"},
             {["app"], "must be at most 3 characters long"}
           ]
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
