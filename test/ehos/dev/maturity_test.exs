defmodule Ehos.Dev.MaturityTest do
  use ExUnit.Case, async: true

  alias Ehos.Dev.Maturity

  @moduletag evidence: "D-106"
  @moduletag :tmp_dir

  # A repository of its own: two records, a gap, a stage's evidence, a plan, ROADMAP and the old
  # document, so each badge can be shown true and false.
  setup %{tmp_dir: dir} do
    write = fn path, text ->
      path = Path.join(dir, path)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, text)
    end

    write.("docs/ADR.md", """
    <a id="d-07"></a>**D-07 · Five kinds of principal.** One path.

    <a id="d-23"></a>**D-23 · Kubernetes runs it.** *Status: proposed.*

    | <a id="g-17"></a>G-17 | **An approval has no store.** |
    """)

    write.("docs/adr/0041-integration-events.md", "---\nstatus: proposed\n---\n")
    write.("docs/adr/0105-promotion.md", "---\nstatus: accepted\n---\n")
    write.("docs/evidence/stage-5.md", "Done.\n")
    write.("docs/plans/stage-8.md", "Plan.\n")
    write.("docs/ROADMAP.md", "## After that, in rough order\n")
    write.("docs/ARCHITECTURE.md", "## 5.5 How a change reaches production\n")

    page = fn area, id, badge ->
      write.("docs/architecture/#{area}/#{id}.md", "# #{id}\n\n**Maturity:** [#{badge}](x)\n")
    end

    %{dir: dir, page: page, write: write}
  end

  defp problems(concepts, dir), do: Enum.join(Maturity.problems(concepts, dir), "\n")

  test "a badge that names what makes it true holds", %{dir: dir, page: page} do
    concepts = %{
      "a" => %{"area" => "operation", "badge" => "built", "stages" => [5]},
      "b" => %{"area" => "operation", "badge" => "built", "pulls" => [512]},
      "c" => %{"area" => "operation", "badge" => "building", "plans" => ["stage-8.md"]},
      "d" => %{"area" => "operation", "badge" => "decided", "records" => ["D-105", "D-07"]},
      "e" => %{
        "area" => "system",
        "badge" => "idea",
        "roadmap" => "after-that-in-rough-order"
      },
      "f" => %{
        "area" => "agreement",
        "badge" => "open",
        "gaps" => ["G-17"],
        "legacy" => "55-how-a-change-reaches-production"
      }
    }

    for {id, concept} <- concepts,
        do: page.(concept["area"], id, Maturity.label(concept["badge"]))

    assert Maturity.problems(concepts, dir) == []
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
      "nothing" => %{"area" => "x", "badge" => "planned"},
      "gone" => %{"area" => "x", "badge" => "planned", "plans" => ["stage-0.md"]},
      "heading" => %{"area" => "x", "badge" => "idea", "roadmap" => "nowhere"},
      "gap" => %{"area" => "x", "badge" => "open", "gaps" => ["G-99"]},
      "record" => %{"area" => "x", "badge" => "open", "gaps" => ["G-17"], "records" => ["D-999"]},
      "legacy" => %{"area" => "x", "badge" => "open", "gaps" => ["G-17"], "legacy" => "no-such"},
      "odd" => %{"area" => "x", "badge" => "maybe"}
    }

    for {id, concept} <- concepts,
        concept["badge"] != "maybe",
        do: page.("x", id, Maturity.label(concept["badge"]))

    found = problems(concepts, dir)

    assert found =~ "built is built and names no pull request, stage or release"
    assert found =~ "unproven names stage 99, which has no evidence"
    assert found =~ "interim is interim and cites no record"
    assert found =~ "proposed is decided, but D-41 is proposed"
    assert found =~ "early is decided, but D-23 is proposed"
    assert found =~ "nothing is planned and names no plan or ROADMAP section"
    assert found =~ "gone names the plan stage-0.md, which does not exist"
    assert found =~ "heading names ROADMAP.md#nowhere, which has no such heading"
    assert found =~ "gap cites G-99, which ADR.md does not hold"
    assert found =~ "record cites D-999, which no record holds"
    assert found =~ "legacy names the old section #no-such"
    assert found =~ ~s(odd has the badge "maybe")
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

    page.("x", "other", "Planned")
    write.("docs/architecture/x/bare.md", "# bare\n")

    found = problems(concepts, dir)

    assert found =~ "other.md shows Planned, and maturity.yml says Built"
    assert found =~ "bare.md shows no Maturity line"
    assert found =~ "missing.md does not exist"
  end

  test "a page names a stage only in a link, the old document aside", %{dir: dir, write: write} do
    write.("docs/architecture/a.md", "Built in Stage 8.\n")
    write.("docs/architecture/b.md", "Built in [Stage 8](../plans/stage-8.md).\n")
    write.("docs/architecture/ARCHITECTURE-legacy.md", "Stage 5 closed.\n")

    found = problems(%{}, dir)

    assert found =~ "a.md names a stage outside a link"
    refute found =~ "b.md"
    refute found =~ "legacy"
  end

  test "GitHub's anchor of a heading" do
    assert Maturity.slug("5.5 How a change reaches production") ==
             "55-how-a-change-reaches-production"

    assert Maturity.slug("`ehosctl` and its two planes") == "ehosctl-and-its-two-planes"
  end

  test "this repository's badges hold" do
    assert Maturity.problems(Maturity.concepts()) == []
  end
end
