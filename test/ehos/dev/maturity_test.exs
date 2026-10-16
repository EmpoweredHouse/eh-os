defmodule Ehos.Dev.MaturityTest do
  use ExUnit.Case, async: true

  alias Ehos.Dev.Maturity

  @moduletag evidence: "D-106"
  @moduletag :tmp_dir

  @areas %{"x" => "X", "operation" => "Operation", "system" => "System", "agreement" => "A"}

  # A repository of its own, in the shapes the real files have: early records in ADR.md, one with a
  # status, one superseded; a closed gap and an open one; a stage's evidence; a plan; ROADMAP; and
  # the old document with a fenced heading and a repeated one.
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
    write.("docs/evidence/stage-5.md", "# Stage 5\n")
    write.("docs/plans/stage-8.md", "# Plan\n")
    write.("docs/ROADMAP.md", "# Roadmap\n\n## After that, in rough order\n")

    write.("docs/ARCHITECTURE.md", """
    # Architecture

    ## 5.5 How a change reaches production

    ```
    # not-a-heading
    ```

    ### Deployment

    ### Deployment
    """)

    page = fn area, id, badge, concept ->
      interim = if concept["interim"], do: ", interim", else: ""
      gaps = Enum.join(concept["gaps"] || [], ", ")

      write.(
        "docs/architecture/#{area}/#{id}.md",
        "# #{id}\n\n**Maturity:** [#{badge}](x)#{interim}\n\n**Gaps:** #{gaps}\n"
      )
    end

    %{dir: dir, page: page, write: write}
  end

  defp yaml(concepts), do: %{"areas" => @areas, "concepts" => concepts}
  defp problems(concepts, dir), do: Enum.join(Maturity.problems(yaml(concepts), dir), "\n")

  defp pages(concepts, page) do
    for {id, concept} <- concepts,
        is_map(concept),
        label = Maturity.label(concept["badge"]),
        label != nil do
      page.(concept["area"], id, label, concept)
    end
  end

  test "a badge that names what makes it true holds", %{dir: dir, page: page} do
    concepts = %{
      "a" => %{"area" => "operation", "badge" => "built", "stages" => [5]},
      "b" => %{
        "area" => "operation",
        "badge" => "built",
        "pulls" => [512],
        "interim" => true,
        "records" => ["D-105"],
        "gaps" => ["G-17"]
      },
      "c" => %{"area" => "operation", "badge" => "building", "plans" => ["stage-8.md"]},
      "d" => %{"area" => "operation", "badge" => "decided", "records" => ["D-105", "D-07"]},
      "e" => %{"area" => "system", "badge" => "idea", "roadmap" => "after-that-in-rough-order"},
      "p" => %{"area" => "system", "badge" => "planned", "records" => ["D-41"]},
      "f" => %{
        "area" => "agreement",
        "badge" => "open",
        "gaps" => ["G-17"],
        "legacy" => "55-how-a-change-reaches-production"
      },
      "g" => %{
        "area" => "operation",
        "badge" => "open",
        "gaps" => ["G-17"],
        "legacy" => "deployment-1"
      }
    }

    pages(concepts, page)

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
      "legacy" => %{"area" => "x", "badge" => "open", "gaps" => ["G-17"], "legacy" => "no-such"},
      "fenced" => %{
        "area" => "x",
        "badge" => "open",
        "gaps" => ["G-17"],
        "legacy" => "not-a-heading"
      }
    }

    pages(concepts, page)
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
          "legacy names the old section #no-such",
          "fenced names the old section #not-a-heading"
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
      "legacy" => %{"area" => "x", "badge" => "built", "pulls" => [1], "legacy" => 5},
      "flag" => %{"area" => "x", "badge" => "built", "pulls" => [1], "interim" => "yes"},
      "nested" => %{"area" => "x", "badge" => "built", "stages" => [%{"n" => 5}]}
    }

    found = problems(concepts, dir)

    assert found =~ ~s(plan's plans holds "../../mix.exs", which is not a plan's name)
    assert found =~ ~s(stage's stages holds "../x", which is not a stage's name)
    assert found =~ "roadmap's roadmap is not an anchor"
    assert found =~ "legacy's legacy is not an anchor"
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

  test "a page that shows another badge, no badge, or is missing, is refused", %{
    dir: dir,
    page: page,
    write: write
  } do
    concepts = %{
      "other" => %{"area" => "x", "badge" => "built", "pulls" => [1]},
      "bare" => %{"area" => "x", "badge" => "built", "pulls" => [1]},
      "missing" => %{"area" => "x", "badge" => "built", "pulls" => [1]}
    }

    page.("x", "other", "Planned", %{})
    write.("docs/architecture/x/bare.md", "# bare\n")
    write.("docs/architecture/x/stray.md", "# stray\n\n**Maturity:** Built\n")

    write.("docs/architecture/x.md", """
    | Concept | Maturity |
    | --- | --- |
    | [Other](x/other.md) | Built |
    | [Bare](x/bare.md) | Planned |
    | [Stray](x/stray.md) | Built |
    """)

    found = problems(concepts, dir)

    assert found =~ "other.md shows Planned, and maturity.yml says Built"
    assert found =~ "bare.md shows no Maturity line"
    assert found =~ "missing.md does not exist"
    assert found =~ "x.md shows bare as Planned, and maturity.yml says Built"
    assert found =~ "x.md lists stray, which maturity.yml does not"
    assert found =~ "stray.md has no entry in maturity.yml"
  end

  test "a page says interim and shows the gaps when the file does", %{dir: dir, write: write} do
    concepts = %{
      "quiet" => %{
        "area" => "x",
        "badge" => "built",
        "pulls" => [1],
        "interim" => true,
        "records" => ["D-105"],
        "gaps" => ["G-17"]
      }
    }

    write.("docs/architecture/x/quiet.md", "# quiet\n\n**Maturity:** [Built](x)\n")
    found = problems(concepts, dir)

    assert found =~ "quiet.md and maturity.yml disagree on whether it is interim"
    assert found =~ "quiet.md does not show G-17, which maturity.yml cites"
  end

  test "a page names a stage only in a link, the old document aside", %{dir: dir, write: write} do
    write.("docs/ARCHITECTURE.md", "Built in Stage 3.\n")
    write.("docs/architecture/x/ARCHITECTURE-legacy.md", "Stage 4 closed.\n")
    write.("docs/architecture/a.md", "Built in Stage 8.\n")
    write.("docs/architecture/b.md", "Built in [Stage 8](../plans/stage-8.md).\n")
    write.("docs/architecture/c.md", "Built in stages 8 and 9.\n")
    write.("docs/architecture/d.md", "Built in [Stage 8][plan].\n\n[plan]: ../plans/stage-8.md\n")
    write.("docs/architecture/e.md", "Built in [Stage 8].\n\n[Stage 8]: ../ROADMAP.md#stage-8\n")
    write.("docs/architecture/ARCHITECTURE-legacy.md", "Stage 5 closed.\n")

    found = problems(%{}, dir)

    assert found =~ "a.md names a stage outside a link"
    assert found =~ "c.md names a stage outside a link"
    assert found =~ "docs/ARCHITECTURE.md names a stage outside a link"
    assert found =~ "x/ARCHITECTURE-legacy.md names a stage outside a link"
    refute found =~ "b.md"
    refute found =~ "d.md"
    refute found =~ "e.md"
    refute found =~ "architecture/ARCHITECTURE-legacy.md names"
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

    File.write!(file, "areas: {x: X}\n")
    assert {:error, _no_concepts} = Maturity.read(file)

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
