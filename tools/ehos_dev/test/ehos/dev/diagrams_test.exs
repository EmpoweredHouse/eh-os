defmodule Ehos.Dev.DiagramsTest do
  # What eh-os gives ehos_diagrams (D-153): its vocabulary and its pages. How a source is checked
  # and written is the package's, and its tests are in ehos-tools.
  use ExUnit.Case, async: true

  alias Ehos.Dev.Diagrams
  alias Ehos.Dev.Maturity

  @moduletag evidence: "D-107"

  describe "the vocabulary" do
    @describetag :tmp_dir

    test "reads the words never read alone from the glossary's list", %{tmp_dir: dir} do
      page = Path.join(dir, "glossary.md")

      File.write!(page, """
      A word a person can confuse is never shown alone:

      - a person reads "role binding" or "resource binding", never "binding";
      - "sign-in agreement", never "agreement"; "the agreement", alone, is the area.

      ## The words

      | **Grant** | A capability given. |
      """)

      assert Diagrams.alone(page) == [
               {"binding", ["role binding", "resource binding"]},
               {"agreement", ["sign-in agreement", "the agreement"]}
             ]

      File.write!(page, """
      - "role binding", never "binding" or "bindings alone";
      - "installation administrator",
        never "administrator" for a person.

      ## The words
      """)

      assert Diagrams.alone(page) == [
               {"binding", ["role binding"]},
               {"administrator", ["installation administrator"]}
             ]

      File.write!(page, ~s(- "a b", never "c;\n\n## The words\n))
      assert_raise RuntimeError, ~r/with no quoted word/, fn -> Diagrams.alone(page) end

      File.write!(page, "Nothing here.\n\n## The words\n")

      assert_raise RuntimeError, ~r/lists no word a person never reads alone/, fn ->
        Diagrams.alone(page)
      end
    end

    test "takes each concept's badge from maturity.yml", %{tmp_dir: dir} do
      glossary = Path.join(dir, "glossary.md")

      File.write!(
        glossary,
        ~s(- "role binding", never "binding".\n\n## The words\n\n| **Grant** | x |\n)
      )

      maturity = Path.join(dir, "maturity.yml")
      File.write!(maturity, "areas:\n  x: X\nconcepts:\n  one:\n    area: x\n    badge: open\n")

      assert %{words: ["grant"], concepts: %{"one" => "open"}} =
               Diagrams.vocabulary(glossary, maturity)

      File.write!(maturity, "areas:\n  x: X\nconcepts:\n  one:\n    area: x\n    badge: 1\n")
      assert %{concepts: concepts} = Diagrams.vocabulary(glossary, maturity)
      assert concepts == %{}

      File.write!(maturity, "not: [yaml")
      assert_raise RuntimeError, fn -> Diagrams.vocabulary(glossary, maturity) end
    end

    test "of this repository is maturity.yml's badges and the glossary's four words never alone" do
      assert {:ok, %{"concepts" => concepts}} = Maturity.read()
      %{concepts: badged, alone: alone} = Diagrams.vocabulary()

      assert map_size(badged) == map_size(concepts)
      assert Enum.map(alone, &elem(&1, 0)) == ~w(binding administrator template agreement)

      assert {"agreement",
              [
                "sign-in agreement",
                "people agreement",
                "mail agreement",
                "service agreement",
                "the agreement"
              ]} in alone
    end
  end

  describe "the badges" do
    test "are maturity.yml's, each outlined as D-106 says, a built part not at all" do
      assert Diagrams.vocabulary().badges == [
               {"built", :none},
               {"building", :solid},
               {"decided", :solid},
               {"planned", :dashed},
               {"idea", :dotted},
               {"open", :muted}
             ]
    end
  end

  describe "the pages" do
    @describetag :tmp_dir

    test "of this repository hold nothing wrong" do
      assert Diagrams.page_problems() == []
      assert Ehos.Dev.path("docs/plans/architecture-documentation.md") in Diagrams.documents()
    end

    test "read the glossary's words from its own section only", %{tmp_dir: dir} do
      page = Path.join(dir, "page.txt")

      File.write!(page, """
      ## The words

      | Word | What it means here |
      | --- | --- |
      | **Grant** | A capability given. |

      ## How real a part is

      | **Widget** | Not a word. |
      """)

      assert Diagrams.glossary(page) == ["grant"]
    end

    test "say plainly when the glossary's section is gone", %{tmp_dir: dir} do
      page = Path.join(dir, "page.txt")
      File.write!(page, "No glossary here. The words it uses are elsewhere.\n")

      assert_raise RuntimeError, ~r/has no section "## The words"/, fn ->
        Diagrams.glossary(page)
      end
    end

    test "read the glossary's words from glossary.md" do
      words = Diagrams.glossary()

      assert "governance plane" in words
      assert "role binding" in words
      assert "ehos.yaml" in words
    end
  end
end
