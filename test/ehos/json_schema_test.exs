defmodule Ehos.JsonSchemaTest do
  use ExUnit.Case, async: true

  alias Ehos.JsonSchema

  describe "ecma/1" do
    test "writes each $ that ends the text as \\z, at any depth, and nothing else" do
      schema = %{
        "pattern" => "^[a-z]+$",
        "properties" => %{
          "pattern" => %{"type" => "string", "pattern" => "^a$|^b$"},
          "price" => %{"pattern" => "^\\$[0-9]+[$€]$"}
        },
        "items" => [%{"pattern" => "^x$"}, "^y$"],
        "description" => "ends with $"
      }

      assert JsonSchema.ecma(schema) == %{
               "pattern" => "^[a-z]+\\z",
               "properties" => %{
                 "pattern" => %{"type" => "string", "pattern" => "^a\\z|^b\\z"},
                 "price" => %{"pattern" => "^\\$[0-9]+[$€]\\z"}
               },
               "items" => [%{"pattern" => "^x\\z"}, "^y$"],
               "description" => "ends with $"
             }
    end

    test "rewrites patternProperties' names, and leaves what const, enum, default and examples hold" do
      schema = %{
        "patternProperties" => %{"^x-[a-z]+$" => %{"pattern" => "^v$"}},
        "properties" => %{
          "default" => %{"pattern" => "^e$"},
          "rule" => %{
            "const" => %{"pattern" => "a$"},
            "enum" => [%{"pattern" => "b$"}],
            "default" => %{"pattern" => "c$"},
            "examples" => [%{"pattern" => "d$"}]
          }
        }
      }

      assert JsonSchema.ecma(schema) == %{
               "patternProperties" => %{"^x-[a-z]+\\z" => %{"pattern" => "^v\\z"}},
               "properties" => %{schema["properties"] | "default" => %{"pattern" => "^e\\z"}}
             }
    end

    test "a schema JSV builds from it refuses a final line break, and takes the same text without" do
      root = JSV.build!(JsonSchema.ecma(%{"type" => "string", "pattern" => "^[0-9a-f]+$"}))

      assert JSV.validate("ab12", root) == {:ok, "ab12"}
      assert {:error, _} = JSV.validate("ab12\n", root)
      assert {:error, _} = JSV.validate("ab12\nff", root)

      # Built as written, JSV takes it: what #893 found.
      assert {:ok, _} =
               JSV.validate(
                 "ab12\n",
                 JSV.build!(%{"type" => "string", "pattern" => "^[0-9a-f]+$"})
               )
    end
  end
end
