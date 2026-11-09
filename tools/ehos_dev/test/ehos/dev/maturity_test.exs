defmodule Ehos.Dev.MaturityTest do
  use ExUnit.Case, async: true

  alias Ehos.Dev.Maturity

  @moduletag evidence: "D-106"
  @moduletag :tmp_dir

  @areas %{"x" => "X", "operation" => "Operation", "system" => "System", "agreement" => "A"}

  # A repository of its own, in the shapes the real files have: early records in ADR.md, one with a
  # status, one superseded; a closed gap and an open one; a stage's evidence; a plan; ROADMAP; the
  # index of records, one marked as not architecture; the top page; and an area page for each area.
  setup %{tmp_dir: dir} do
    write = fn path, text ->
      path = Path.join(dir, path)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, text)
    end

    write.("docs/ADR.md", """
    # Records

    <a id="d-01"></a>**D-01 · Queries are not in the contract.** *Superseded by D-40 (proposed).*

    <a id="d-07"></a>**D-07 · Five kinds of principal.** One path.

    <a id="d-23"></a>**D-23 · Kubernetes runs it.** *Status: Proposed.*

    | <a id="g-4"></a>~~[G-4](#g-4)~~ | ~~Capability taxonomy.~~ Closed by D-15. |
    | <a id="g-17"></a>G-17 | **An approval has no store.** |
    """)

    write.("docs/adr/0041-integration-events.md", "---\nstatus: proposed\n---\n")
    write.("docs/adr/0105-promotion.md", "---\nstatus: accepted\n---\n")
    write.("docs/adr/0106-three-levels.md", "---\nstatus: accepted\n---\n")
    write.("docs/evidence/stage-5.md", "# Stage 5\n")
    write.("docs/plans/stage-8.md", "# Plan\n")
    write.("docs/ROADMAP.md", "# Roadmap\n\n## After that, in rough order\n")

    write.("docs/adr/README.md", """
    | # | Area | Decision | Status |
    | --- | --- | --- | --- |
    | [D-07](../ADR.md#d-07) | [Authority](../architecture/authority.md) | Five | accepted |
    | [D-105](0105-promotion.md) | [Operation](../architecture/operation.md) | Promotion | accepted |
    | [D-106](0106-three-levels.md) | Not architecture | Three levels | accepted |
    """)

    write.("docs/ARCHITECTURE.md", "# Architecture\n")

    for {area, _title} <- @areas do
      write.("docs/architecture/#{area}.md", "# #{area}\n\n#{region("area #{area}")}")
    end

    page = fn area, id ->
      write.(
        "docs/architecture/#{area}/#{id}.md",
        "# #{id}\n\n#{region("concept #{id}")}\nProse.\n"
      )
    end

    %{dir: dir, page: page, write: write}
  end

  defp region(name), do: "<!-- generated: #{name} -->\n<!-- /generated -->\n"

  defp yaml(concepts), do: %{"areas" => @areas, "concepts" => concepts}
  defp problems(concepts, dir), do: Enum.join(Maturity.problems(yaml(concepts), dir), "\n")

  # Each concept's page with an empty region, then every region written as `mix ehos.gen.diagrams`
  # writes it.
  defp pages(concepts, page, dir) do
    for {id, concept} <- concepts, is_map(concept), do: page.(concept["area"], id)
    fill(yaml(concepts), dir)
  end

  defp fill(yaml, dir), do: Maturity.write(yaml, dir)

  defp read(dir, path), do: File.read!(Path.join(dir, path))

  test "a badge that names what makes it true holds", %{dir: dir, page: page} do
    concepts = %{
      "a" => %{"area" => "operation", "title" => "A", "badge" => "built", "stages" => [5]},
      "b" => %{
        "area" => "operation",
        "title" => "B",
        "badge" => "built",
        "pulls" => [512],
        "interim" => true,
        "records" => ["D-105"],
        "gaps" => ["G-17"]
      },
      "c" => %{
        "area" => "operation",
        "title" => "C",
        "badge" => "building",
        "plans" => ["stage-8.md"]
      },
      "d" => %{
        "area" => "operation",
        "title" => "D",
        "badge" => "decided",
        "records" => ["D-105", "D-07"]
      },
      "e" => %{
        "area" => "system",
        "title" => "E",
        "badge" => "idea",
        "roadmap" => "after-that-in-rough-order"
      },
      "p" => %{"area" => "system", "title" => "P", "badge" => "planned", "records" => ["D-41"]},
      "f" => %{"area" => "agreement", "title" => "F", "badge" => "open", "gaps" => ["G-17"]}
    }

    pages(concepts, page, dir)

    assert Maturity.problems(yaml(concepts), dir) == []
  end

  test "a badge that names nothing, or something that is not there, is refused", %{
    dir: dir,
    page: page
  } do
    concepts = %{
      "built" => %{"area" => "x", "badge" => "built"},
      "unproven" => %{"area" => "x", "badge" => "built", "stages" => [99]},
      "interim" => %{"area" => "x", "badge" => "built", "pulls" => [1], "interim" => true},
      "proposed" => %{"area" => "x", "badge" => "decided", "records" => ["D-41"]},
      "early" => %{"area" => "x", "badge" => "decided", "records" => ["D-23"]},
      "superseded" => %{"area" => "x", "badge" => "decided", "records" => ["D-01"]},
      "nothing" => %{"area" => "x", "badge" => "planned"},
      "gone" => %{"area" => "x", "badge" => "planned", "plans" => ["stage-0.md"]},
      "heading" => %{"area" => "x", "badge" => "idea", "roadmap" => "nowhere"},
      "gap" => %{"area" => "x", "badge" => "open", "gaps" => ["G-99"]},
      "closed" => %{"area" => "x", "badge" => "open", "gaps" => ["G-4"]},
      "record" => %{"area" => "x", "badge" => "open", "gaps" => ["G-17"], "records" => ["D-999"]},
      "stray" => %{"area" => "x", "badge" => "built", "legacy" => "deployment"}
    }

    pages(concepts, page, dir)
    found = problems(concepts, dir)

    for expected <- [
          "built is built and names no pull request, stage or release",
          "unproven names stage 99, which has no evidence",
          "interim is interim and cites no record",
          "proposed is decided, but D-41 is proposed",
          "early is decided, but D-23 is proposed",
          "superseded is decided, but D-01 is superseded",
          "nothing is planned and names no plan or ROADMAP section or proposed record",
          "gone names the plan stage-0.md, which does not exist",
          "heading names ROADMAP.md#nowhere, which has no such heading",
          "gap cites G-99, which ADR.md does not hold",
          "closed cites G-4, which ADR.md has closed",
          "record cites D-999, which no record holds",
          ~s(stray has "legacy", which maturity.yml does not use),
          "stray is built and names no pull request, stage or release"
        ] do
      assert found =~ expected
    end
  end

  test "an entry of the wrong shape is reported, never a crash", %{dir: dir} do
    concepts = %{
      "typo" => %{"area" => "x", "badge" => "buildt"},
      "nowhere" => %{"area" => "../../etc", "badge" => "built"},
      "scalar" => %{"area" => "x", "badge" => "decided", "records" => "D-07"},
      "flat" => "built",
      "../up" => %{"area" => "x", "badge" => "built"},
      "plan" => %{"area" => "x", "badge" => "building", "plans" => ["../../mix.exs"]},
      "stage" => %{"area" => "x", "badge" => "built", "stages" => ["../x"]},
      "roadmap" => %{"area" => "x", "badge" => "planned", "roadmap" => ["x"]},
      "legacy" => %{
        "area" => "x",
        "badge" => "built",
        "pulls" => [1],
        "legacy" => "55-how-a-change-reaches-production"
      },
      "flag" => %{"area" => "x", "badge" => "built", "pulls" => [1], "interim" => "yes"},
      "nested" => %{"area" => "x", "badge" => "built", "stages" => [%{"n" => 5}]}
    }

    found = problems(concepts, dir)

    assert found =~ ~s(plan's plans holds "../../mix.exs", which is not a plan's name)
    assert found =~ ~s(stage's stages holds "../x", which is not a stage's name)
    assert found =~ "roadmap's roadmap is not an anchor"
    assert found =~ ~s(legacy has "legacy", which maturity.yml does not use)
    assert found =~ "flag's interim is not true or false"
    assert found =~ "nested's stages is not a list"

    bad_areas =
      Maturity.problems(%{"areas" => %{1 => "X", "../.." => "Up"}, "concepts" => %{}}, dir)
      |> Enum.join("\n")

    assert bad_areas =~ "1 is not an area's name"
    assert bad_areas =~ ~s("../.." is not an area's name)

    assert found =~ ~s(typo has the badge "buildt", which is none of)
    assert found =~ ~s(nowhere is in the area "../../etc", which areas: does not list)
    assert found =~ "scalar's records is not a list"
    assert found =~ "flat is not a mapping"
    assert found =~ ~s("../up" is not a concept's name)
  end

  test "a concept's lines and its area's table are written from the file, the prose kept", %{
    dir: dir,
    page: page,
    write: write
  } do
    concepts = %{
      "b" => %{
        "area" => "operation",
        "title" => "`B` is built",
        "badge" => "built",
        "stages" => [5],
        "pulls" => [512],
        "interim" => true,
        "records" => ["D-105", "D-07", "D-41"],
        "gaps" => ["G-17"]
      },
      "a" => %{"area" => "operation", "title" => "A", "badge" => "decided", "records" => ["D-07"]},
      "o" => %{"area" => "agreement", "title" => "O", "badge" => "open", "gaps" => ["G-17"]}
    }

    write.("docs/architecture/operation.md", """
    # Operation

    Before.

    #{region("area operation")}
    After.

    ```
    <!-- generated: area operation -->
    ```
    """)

    pages(concepts, page, dir)
    # The file's order, which the YAML mapping does not keep: b before a.
    pages = Maturity.pages(Map.put(yaml(concepts), :order, ["o", "b", "a"]), dir)
    fill(Map.put(yaml(concepts), :order, ["o", "b", "a"]), dir)

    assert read(dir, "docs/architecture/operation/b.md") == """
           # b

           <!-- generated: concept b -->

           **Maturity:** [Built](../../evidence/stage-5.md), interim ([what it means](../glossary.md#how-real-a-part-is))

           **Records:** [D-07](../../ADR.md#d-07), [D-41](../../adr/0041-integration-events.md) (proposed), [D-105](../../adr/0105-promotion.md)

           **Known gaps:** [G-17](../../ADR.md#g-17)

           <!-- /generated -->

           Prose.
           """

    assert read(dir, "docs/architecture/operation/a.md") =~
             "**Maturity:** [Decided](../../ADR.md#d-07) ("

    assert read(dir, "docs/architecture/agreement/o.md") =~
             "**Maturity:** [Open](../../ADR.md#g-17) ("

    assert read(dir, "docs/architecture/operation.md") == """
           # Operation

           Before.

           <!-- generated: area operation -->

           | Concept | Maturity |
           | --- | --- |
           | [`B` is built](operation/b.md) | Built |
           | [A](operation/a.md) | Decided |

           <!-- /generated -->

           After.

           ```
           <!-- generated: area operation -->
           ```
           """

    # Writing again changes nothing.
    assert Maturity.pages(Map.put(yaml(concepts), :order, ["o", "b", "a"]), dir) == pages
    assert {_filled, []} = pages
  end

  test "a line edited by hand, or a region missing, misplaced or malformed, is refused", %{
    dir: dir,
    page: page,
    write: write
  } do
    concepts =
      for id <- ~w(edited missing other shared stray open twice gone),
          into: %{},
          do: {id, %{"area" => "x", "title" => id, "badge" => "decided", "records" => ["D-07"]}}

    pages(concepts, page, dir)

    edited = read(dir, "docs/architecture/x/edited.md")
    write.("docs/architecture/x/edited.md", String.replace(edited, "[D-07]", "[D-105]"))
    write.("docs/architecture/x/missing.md", "# missing\n\n**Maturity:** Decided\n")
    write.("docs/architecture/x/other.md", "# other\n\n#{region("concept edited")}")

    write.(
      "docs/architecture/x/shared.md",
      "# shared\n\nText <!-- generated: concept shared -->\n"
    )

    write.("docs/architecture/x/stray.md", "# stray\n\n<!-- / generated -->\n")
    write.("docs/architecture/x/open.md", "# open\n\n<!-- generated: concept open -->\n")

    write.(
      "docs/architecture/x/twice.md",
      "# twice\n\n#{region("concept twice")}\n#{region("concept twice")}"
    )

    File.rm!(Path.join(dir, "docs/architecture/x/gone.md"))
    write.("docs/architecture/x.md", "# X\n\n| Concept | Maturity |\n")
    write.("docs/architecture/x/orphan.md", "# orphan\n")

    found = problems(concepts, dir)

    for expected <- [
          "x/edited.md differs from maturity.yml. Run `mix ehos.gen.diagrams` and commit it.",
          "x/missing.md has no region `<!-- generated: concept missing -->`",
          ~s(x/other.md:3 opens a region for "concept edited"; this page's is concept other),
          ~s(x/shared.md:3 holds "Text <!-- generated: concept shared -->"),
          ~s(x/stray.md:3 holds "<!-- / generated -->"),
          "x/open.md: the generated region at line 3 is not closed",
          "x/twice.md holds the region for concept twice more than once",
          "x/gone.md does not exist",
          "architecture/x.md has no region `<!-- generated: area x -->`",
          "x/orphan.md has no entry in maturity.yml"
        ] do
      assert found =~ expected
    end

    # A page that cannot be read is never written.
    {filled, _unreadable} = Maturity.pages(yaml(concepts), dir)
    refute Enum.any?(Map.keys(filled), &String.ends_with?(&1, "/shared.md"))
  end

  test "a region never drops fenced code, nor leaves a written line beside it", %{
    dir: dir,
    page: page,
    write: write
  } do
    concepts =
      for id <- ~w(fenced hand),
          into: %{},
          do: {id, %{"area" => "x", "title" => id, "badge" => "decided", "records" => ["D-07"]}}

    pages(concepts, page, dir)

    fenced = """
    # fenced

    <!-- generated: concept fenced -->

    Prose the author wrote.

    ```
    <!-- /generated -->
    ```
    """

    write.("docs/architecture/x/fenced.md", fenced)
    hand = read(dir, "docs/architecture/x/hand.md") <> "\n   **Gaps:** [G-17](x)\n"
    write.("docs/architecture/x/hand.md", hand)

    found = problems(concepts, dir)

    assert found =~ "x/fenced.md: the generated region at line 3 runs into fenced code"
    assert found =~ "x/hand.md:13 holds a line its generated region writes"

    {filled, _unreadable} = Maturity.pages(yaml(concepts), dir)
    refute Enum.any?(Map.keys(filled), &String.ends_with?(&1, "/fenced.md"))
    assert read(dir, "docs/architecture/x/fenced.md") == fenced
  end

  test "a value the shape check lets through never crashes the pages", %{dir: dir, page: page} do
    concepts = %{
      "number" => %{"area" => "x", "title" => "N", "badge" => "open", "gaps" => [18]},
      "line" => %{"area" => "x", "title" => "L", "badge" => "built", "stages" => ["11\n"]},
      "bar" => %{"area" => "x", "title" => "A | B", "badge" => "decided", "records" => ["D-07"]},
      "slash" => %{
        "area" => "x",
        "title" => "Under C:\\",
        "badge" => "decided",
        "records" => ["D-07"]
      },
      "huge" => %{"area" => "x", "title" => "H", "badge" => "built", "stages" => [12_345_678_901]},
      "map" => %{
        "area" => "x",
        "title" => %{"a" => 1},
        "badge" => "decided",
        "records" => ["D-07"]
      }
    }

    pages(concepts, page, dir)
    found = problems(concepts, dir)

    assert found =~ "number cites 18, which ADR.md does not hold"
    assert found =~ ~s(huge's stages holds 12345678901, which is not a stage's name)
    assert found =~ ~s(line's stages holds "11\\n", which is not a stage's name)
    assert found =~ "bar has no title, or one with a bar, a bracket, a backslash or a line break"
    assert found =~ "map has no title, or one with a bar, a bracket, a backslash or a line break"

    assert found =~
             "slash has no title, or one with a bar, a bracket, a backslash or a line break"

    assert read(dir, "docs/architecture/x.md") =~ "| [bar](x/bar.md) | Decided |"
  end

  test "an opener padded with a long run of spaces is read at once", %{dir: dir, write: write} do
    concepts = %{
      "a" => %{"area" => "x", "title" => "A", "badge" => "decided", "records" => ["D-07"]}
    }

    padded = "<!-- generated:" <> String.duplicate(" ", 50_000) <> "x\n"
    write.("docs/architecture/x/a.md", "# a\n\n" <> String.duplicate(padded, 3))

    {microseconds, found} = :timer.tc(fn -> problems(concepts, dir) end)

    assert found =~ "x/a.md:3 holds"
    assert microseconds < 2_000_000
  end

  test "a page written with CRLF keeps CRLF, and another page's region is reported once", %{
    dir: dir,
    write: write
  } do
    concepts =
      for id <- ~w(crlf both),
          into: %{},
          do: {id, %{"area" => "x", "title" => id, "badge" => "decided", "records" => ["D-07"]}}

    write.(
      "docs/architecture/x/crlf.md",
      "# crlf\r\n\r\n<!-- generated: concept crlf -->\r\n<!-- /generated -->\r\n"
    )

    write.(
      "docs/architecture/x/both.md",
      "# both\n\n#{region("concept both")}\n#{region("concept crlf")}"
    )

    fill(yaml(concepts), dir)
    crlf = read(dir, "docs/architecture/x/crlf.md")

    assert crlf =~ "**Maturity:** [Decided]"
    refute crlf =~ ~r/(?<!\r)\n/
    assert {_filled, problems} = Maturity.pages(yaml(concepts), dir)

    assert Enum.filter(problems, &(&1 =~ "both.md")) == [
             ~s(#{Path.join(dir, "docs/architecture/x/both.md") |> Path.relative_to_cwd()}:6 opens a region for "concept crlf"; this page's is concept both)
           ]
  end

  test "a directory or page no area is, and a key repeated or out of order, are refused", %{
    dir: dir,
    write: write
  } do
    write.("docs/architecture/old/a.md", "# a\n")
    write.("docs/architecture/old.md", "# old\n")
    write.("docs/architecture/glossary.md", "# Glossary\n")
    write.("docs/architecture/diagrams/a.svg", "<svg/>")
    write.("docs/architecture/img/a.svg", "<svg/>")
    found = problems(%{}, dir)

    assert found =~ "docs/architecture/old is no area maturity.yml lists"
    assert found =~ "docs/architecture/old.md is no area maturity.yml lists"
    refute found =~ "glossary.md is no area"
    refute found =~ "diagrams is no area"
    refute found =~ "img is no area"

    file = Path.join(dir, "maturity.yml")

    File.write!(file, """
    areas:
      x: X
    concepts:
      a:
        area: x
      a:
        area: x
    """)

    assert {:error, reason} = Maturity.read(file)
    assert reason =~ "has the key concepts.a twice"

    for {text, key} <- [
          {"areas: {x: X}\nconcepts: {}\nx: [{a: 1, a: 2}]\n", "x.0.a"},
          {"areas: {x: X}\nconcepts: {}\np: {a: 1, a: 2}\nq: {b: 1, b: 2}\n", "p.a"},
          {"areas: {x: X}\nconcepts: {}\n? {k: 1}\n: {b: 1, b: 2}\n", "(complex key).b"},
          {"areas: {x: X}\nconcepts:\n  a:\n    badge: built\n    badge: open\n",
           "concepts.a.badge"},
          {"areas: {x: X, x: Y}\nconcepts: {}\n", "areas.x"},
          {"areas: {x: X}\nconcepts: {a: {area: x, area: y}}\n", "concepts.a.area"}
        ] do
      File.write!(file, text)
      assert {:error, reason} = Maturity.read(file)
      assert reason =~ "has the key #{key} twice"
    end

    # Concepts written as flow mappings over several lines keep the file's order.
    File.write!(file, """
    areas:
      x: X
    concepts:
      zeta: {area: x,
      title: Z, badge: idea}
      alpha: {area: x,
      title: A, badge: idea}
    """)

    assert {:ok, %{order: ["zeta", "alpha"]}} = Maturity.read(file)
  end

  test "writing rewrites a stale page and leaves one it cannot read as it is", %{
    dir: dir,
    page: page,
    write: write
  } do
    concepts =
      for id <- ~w(stale broken),
          into: %{},
          do: {id, %{"area" => "x", "title" => id, "badge" => "decided", "records" => ["D-07"]}}

    for {id, _concept} <- concepts, do: page.("x", id)
    broken = "# broken\n\n<!-- generated: concept broken -->\n"
    write.("docs/architecture/x/broken.md", broken)

    found = Enum.join(Maturity.write(yaml(concepts), dir), "\n")

    assert read(dir, "docs/architecture/x/stale.md") =~
             "**Maturity:** [Decided](../../ADR.md#d-07)"

    assert read(dir, "docs/architecture/x/broken.md") == broken
    assert found =~ "x/broken.md: the generated region at line 3 is not closed"
    refute found =~ "stale.md"
  end

  test "a long line is read at once wherever the check reads one", %{dir: dir, write: write} do
    long = String.duplicate("\\\"", 30_000)
    file = Path.join(dir, "maturity.yml")
    File.write!(file, "areas: {x: X}\nconcepts: {}\n# \"#{long}\ntitle: \"#{long}\n")
    {read_time, _result} = :timer.tc(fn -> Maturity.read(file) end)

    write.("docs/ROADMAP.md", "# Roadmap\n\n## After" <> String.duplicate(" ", 5_000) <> "x\n")

    write.(
      "docs/adr/README.md",
      "| [D-07](../ADR.md#d-07) |" <> String.duplicate(" ", 80_000) <> "x\n"
    )

    write.(
      "docs/ADR.md",
      "<a id=\"g-17\"></a>G-17 | open |\n" <>
        "<a id=\"d-7\"></a>D" <> String.duplicate("1", 80_000) <> "x\n"
    )

    write.("docs/architecture/brackets.md", String.duplicate("[\n", 100_000) <> "])\n")

    write.(
      "docs/ROADMAP.md",
      read(dir, "docs/ROADMAP.md") <> "\n## " <> String.duplicate("[", 100_000) <> "])\n"
    )

    # Closing brackets first, in a comment, then a flow mapping nested deep: each opening counts.
    deep = String.duplicate("{a: ", 5_000) <> "1" <> String.duplicate("}", 5_000)
    closers = "# " <> String.duplicate("}", 5_000)
    File.write!(file, "areas: {x: X}\nconcepts: {}\n#{closers}\nx: #{deep}\n")
    {deep_time, {:error, reason}} = :timer.tc(fn -> Maturity.read(file) end)
    assert reason =~ "opens more than 1024 brackets"

    flow = String.duplicate("[", 40) <> String.duplicate("]", 40)
    File.write!(file, "areas: {x: X}\nconcepts: {}\nx: #{flow}\n")
    assert {:error, reason} = Maturity.read(file)
    assert reason =~ "nests deeper than the 32 levels this file may"

    # Block sequences on one line use no bracket and no indentation.
    dashes = "areas: {x: X}\nconcepts: {}\nx:\n  " <> String.duplicate("- ", 30_000) <> "a\n"
    File.write!(file, dashes)
    {dash_time, {:error, reason}} = :timer.tc(fn -> Maturity.read(file) end)
    assert reason =~ "nests deeper"

    indented = Enum.map_join(0..40, "\n", &(String.duplicate("  ", &1) <> "a#{&1}:")) <> " 1\n"
    File.write!(file, "areas: {x: X}\nconcepts: {}\nx:\n" <> indented)
    assert {:error, reason} = Maturity.read(file)
    assert reason =~ "nests deeper"

    write.("docs/architecture/references.md", String.duplicate("[\n", 100_000) <> "]:\n")

    concepts = %{
      "i" => %{
        "area" => "x",
        "title" => "I",
        "badge" => "idea",
        "roadmap" => "after" <> String.duplicate("-", 5_000) <> "x",
        "records" => ["D-" <> String.duplicate("1", 80_000) <> "x"]
      }
    }

    {check_time, found} = :timer.tc(fn -> problems(concepts, dir) end)

    assert read_time + check_time + deep_time + dash_time < 3_000_000
    refute found =~ "has no such heading"
  end

  test "a release names a version, and a region is never read from code or a shared line", %{
    dir: dir,
    page: page,
    write: write
  } do
    concepts = %{
      "beta" => %{"area" => "x", "title" => "B", "badge" => "built", "releases" => ["0.3 beta"]},
      "code" => %{"area" => "x", "title" => "C", "badge" => "built", "releases" => ["0.9.0"]},
      "tab" => %{"area" => "x", "title" => "T", "badge" => "built", "releases" => ["0.9.0"]},
      "shared" => %{
        "area" => "x",
        "title" => "S",
        "badge" => "built",
        "releases" => ["0.9.0-rc.1"]
      }
    }

    pages(concepts, page, dir)

    code = read(dir, "docs/architecture/x/code.md") <> "\n    <!-- generated: concept code -->\n"
    write.("docs/architecture/x/code.md", code)
    tab = read(dir, "docs/architecture/x/tab.md") <> "\n  \t<!-- generated: concept tab -->\n"
    write.("docs/architecture/x/tab.md", tab)

    write.(
      "docs/architecture/x/shared.md",
      "# shared\n\n<!-- generated: concept shared --><!-- /generated -->\n"
    )

    found = problems(concepts, dir)

    assert found =~ ~s(beta's releases holds "0.3 beta", which is not a release's name)
    refute found =~ "shared's releases"
    refute found =~ "code.md"
    refute found =~ "tab.md"
    assert found =~ "x/shared.md:3 holds"
    refute found =~ ~s(opens a region for "concept shared -->)
  end

  test "an early record ends at the next heading, and its link is found by its padded number", %{
    dir: dir,
    page: page,
    write: write
  } do
    write.("docs/ADR.md", """
    <a id="d-7"></a>**D-07 · Five kinds of principal.** One path.

    ## Gaps

    *Superseded* is how a closed gap's note starts.

    | <a id="g-17"></a>G-17 | **An approval has no store.** |
    """)

    concepts = %{
      "d" => %{
        "area" => "x",
        "title" => "D",
        "badge" => "decided",
        "records" => ["D-07"],
        "gaps" => ["G-17"]
      }
    }

    pages(concepts, page, dir)

    refute problems(concepts, dir) =~ "D-07 is superseded"
    assert read(dir, "docs/architecture/x/d.md") =~ "**Maturity:** [Decided](../../ADR.md#d-7)"
  end

  test "every accepted record and open gap is cited, unless the index says not architecture", %{
    dir: dir,
    page: page,
    write: write
  } do
    concepts = %{
      "a" => %{"area" => "operation", "title" => "A", "badge" => "decided", "records" => ["D-07"]}
    }

    pages(concepts, page, dir)
    found = problems(concepts, dir)

    assert found =~ "G-17 is open in ADR.md, and no concept in maturity.yml cites it"

    assert found =~
             "D-105 is accepted, and no concept in maturity.yml cites it nor does adr/README.md mark it Not architecture"

    refute found =~ "G-4 "
    refute found =~ "D-106"
    refute found =~ "D-41"
    refute found =~ "D-01"

    cited = Map.put(concepts["a"], "records", ["D-07", "D-105", "D-106"])
    cited = %{"a" => Map.put(cited, "gaps", ["G-17"])}
    write.("docs/architecture/operation/a.md", "# a\n\n#{region("concept a")}")
    fill(yaml(cited), dir)

    assert problems(cited, dir) ==
             "D-106 is marked Not architecture in adr/README.md, and a concept in maturity.yml cites it"
  end

  test "the file's concepts keep their order, and a concept has a title", %{dir: dir} do
    file = Path.join(dir, "maturity.yml")

    File.write!(file, """
    areas:
      x: X
    concepts:
      # first
      zeta:
        area: x
        badge: built
      alpha: {area: x, badge: built}
    other:
      beta: {}
    """)

    assert {:ok, %{order: ["zeta", "alpha"]} = yaml} = Maturity.read(file)
    assert Enum.join(Maturity.problems(yaml, dir), "\n") =~ "zeta has no title"
  end

  test "a page names a stage only in a link, the old document's name included", %{
    dir: dir,
    write: write
  } do
    write.("docs/ARCHITECTURE.md", "Built in Stage 3.\n")
    write.("docs/architecture/a.md", "Built in Stage 8.\n")
    write.("docs/architecture/b.md", "Built in [Stage 8](../plans/stage-8.md).\n")
    write.("docs/architecture/c.md", "Built in stages 8 and 9.\n")
    write.("docs/architecture/d.md", "Built in [Stage 8][plan].\n\n[plan]: ../plans/stage-8.md\n")
    write.("docs/architecture/e.md", "Built in [Stage 8].\n\n[Stage 8]: ../ROADMAP.md#stage-8\n")
    write.("docs/architecture/f.md", "Built in [Stage 8](../plans/stage-8_(draft).md).\n")
    write.("docs/architecture/ARCHITECTURE-legacy.md", "Stage 5 closed.\n")

    found = problems(%{}, dir)

    assert found =~ "a.md names a stage outside a link"
    assert found =~ "c.md names a stage outside a link"
    assert found =~ "docs/ARCHITECTURE.md names a stage outside a link"
    assert found =~ "architecture/ARCHITECTURE-legacy.md names a stage outside a link"
    refute found =~ "b.md names a stage"
    refute found =~ "d.md names a stage"
    refute found =~ "e.md names a stage"
    refute found =~ "f.md names a stage"
  end

  test "a file with a YAML anchor or alias is refused before it is read", %{dir: dir} do
    file = Path.join(dir, "maturity.yml")

    File.write!(
      file,
      "areas: {x: X}\nshared: &r [D-07]\nconcepts:\n  a: {area: x, records: *r}\n"
    )

    assert {:error, reason} = Maturity.read(file)
    assert reason =~ "anchor or alias"

    for text <- [
          "areas: {x: X}\nconcepts: {a: {area: x, records: &1 [D-07]}, b: {area: x, records: *1}}\n",
          "areas: {x: X}\nconcepts: {a: {area: x, legacy: &_a s}, b: {area: x, legacy: *_a}}\n"
        ] do
      File.write!(file, text)
      assert {:error, reason} = Maturity.read(file)
      assert reason =~ "anchor or alias"
    end

    File.write!(
      file,
      "# see *the* plan\nareas: {x: X}\nconcepts: {a: {area: x, title: \"What *is* R&D\"}}\n"
    )

    assert {:ok, _yaml} = Maturity.read(file)

    # A quote inside a plain scalar opens no string, so the anchor and the alias after it count.
    File.write!(file, "areas: {x: X}\nconcepts: {}\nx: [it's, &a [1]]\ny: [a\"b, *a]\n")
    assert {:error, reason} = Maturity.read(file)
    assert reason =~ "anchor or alias"

    File.write!(file, "areas: {x: X}\nconcepts: {}\n# " <> String.duplicate("x", 65_536) <> "\n")
    assert {:error, reason} = Maturity.read(file)
    assert reason =~ "more than the 65536 this file may be"

    File.write!(file, <<"areas: {x: X}\nconcepts: {}\n# caf", 0xE9, "\n">>)
    assert {:error, reason} = Maturity.read(file)
    assert reason =~ "is not YAML"

    File.write!(file, "areas: {x: X}\n")
    assert Maturity.read(file) == {:error, "#{file} has no mapping of areas and of concepts"}

    File.write!(file, "areas: {x: X\nconcepts: [")
    assert {:error, reason} = Maturity.read(file)
    assert reason =~ "is not YAML"

    assert {:error, reason} = Maturity.read(Path.join(dir, "absent.yml"))
    assert reason =~ "cannot be read"
  end

  test "GitHub's anchors: headings outside fences, links as text, repeats numbered", %{dir: dir} do
    page = Path.join(dir, "page.txt")

    File.write!(page, """
    # `ehosctl` and its two planes

    ## A [linked](x.md) heading ##

    ```
    # fenced
    ```

    ## Twice
    ## Twice
    #not-a-heading

    ````
    # inside four
    ```
    # still inside
    ````

    ## After
    """)

    anchors = Maturity.anchors(page)

    for anchor <- ~w(ehosctl-and-its-two-planes a-linked-heading twice twice-1),
        do: assert(MapSet.member?(anchors, anchor), anchor)

    refute MapSet.member?(anchors, "fenced")
    refute MapSet.member?(anchors, "inside-four")
    refute MapSet.member?(anchors, "still-inside")
    assert MapSet.member?(anchors, "after")
    refute MapSet.member?(anchors, "not-a-heading")

    assert Maturity.slug("5.5 How a change reaches production") ==
             "55-how-a-change-reaches-production"

    assert Maturity.slug("See [RFC](https://x/Foo_(bar))") == "see-rfc"
  end

  test "this repository's closed gaps read closed" do
    concepts = %{"g" => %{"area" => "evidence", "badge" => "open", "gaps" => ["G-4", "G-6"]}}

    found =
      Enum.join(
        Maturity.problems(%{"areas" => %{"evidence" => "E"}, "concepts" => concepts}),
        "\n"
      )

    assert found =~ "g cites G-4, which ADR.md has closed"
    assert found =~ "g cites G-6, which ADR.md has closed"
  end

  test "this repository's badges hold" do
    assert {:ok, yaml} = Maturity.read()
    assert Maturity.problems(yaml) == []
  end
end
