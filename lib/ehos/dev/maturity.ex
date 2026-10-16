defmodule Ehos.Dev.Maturity do
  @moduledoc """
  How real each concept of the architecture is (D-106), from `docs/architecture/maturity.yml`, held
  to the repository: a badge names what makes it true, and a concept's page shows the same badge.

  | Badge | What it must name |
  | --- | --- |
  | built | a merged pull request, a stage's evidence or a release; `interim` also a record |
  | building | the plan whose step is under way |
  | decided | records, each one accepted |
  | planned, idea | a plan or a ROADMAP section |
  | open | gaps that `docs/ADR.md` holds |

  Every page under `docs/architecture/` is also kept from naming a stage outside a link, so status
  stays in the plans and ROADMAP.
  """

  @file_path "docs/architecture/maturity.yml"
  @root "docs/architecture"
  @badges ~w(built building decided planned idea open)
  @labels %{
    "built" => "Built",
    "building" => "Building",
    "decided" => "Decided",
    "planned" => "Planned",
    "idea" => "Idea",
    "open" => "Open"
  }

  @doc "The file the badges are kept in."
  @spec path() :: Path.t()
  def path, do: @file_path

  @doc "A badge as a page shows it."
  @spec label(String.t()) :: String.t()
  def label(badge), do: Map.fetch!(@labels, badge)

  @doc "Every concept and its entry, from `maturity.yml`, by id."
  @spec concepts(Path.t()) :: %{String.t() => map()}
  # This repository's file, or a test's copy, never a path from a request.
  # sobelow_skip ["Traversal.FileModule"]
  def concepts(file \\ @file_path), do: YamlElixir.read_from_file!(file)["concepts"]

  @doc "The page of a concept."
  @spec page(String.t(), map(), Path.t()) :: Path.t()
  def page(id, concept, root \\ @root), do: Path.join([root, concept["area"], id <> ".md"])

  @doc """
  What the badges get wrong: a badge that names nothing that makes it true, a record that is not
  accepted, a gap or a plan that does not exist, a page whose badge differs, or a page that names a
  stage outside a link. `repo` is the repository's root, a test's copy in tests.
  """
  @spec problems(%{String.t() => map()}, Path.t()) :: [String.t()]
  # Paths under this repository's docs/, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  def problems(concepts, repo \\ ".") do
    statuses = statuses(repo)
    gaps = gaps(repo)
    docs = repo |> Path.join("docs") |> Path.relative_to_cwd()
    root = Path.join(docs, "architecture")

    badges =
      for {id, concept} <- Enum.sort(concepts),
          problem <- concept_problems(id, concept, statuses, gaps, docs),
          do: problem

    pages =
      for {id, concept} <- Enum.sort(concepts),
          page = page(id, concept, root),
          problem <- page_problems(page, concept),
          do: problem

    badges ++ pages ++ stages_named(root)
  end

  defp concept_problems(id, concept, statuses, gaps, docs) do
    badge = concept["badge"]
    records = concept["records"] || []

    unknown =
      for record <- records,
          not Map.has_key?(statuses, record),
          do: "#{id} cites #{record}, which no record holds"

    if badge in @badges do
      unknown ++
        legacy_problems(id, concept, docs) ++
        badge_problems(badge, id, concept, statuses, gaps, docs)
    else
      ["#{id} has the badge #{inspect(badge)}, which is none of #{Enum.join(@badges, ", ")}"]
    end
  end

  # The section of the old document that still holds the concept's material, while it is kept.
  defp legacy_problems(id, concept, docs) do
    legacy = concept["legacy"]

    old =
      Enum.find(
        [
          Path.join(docs, "architecture/ARCHITECTURE-legacy.md"),
          Path.join(docs, "ARCHITECTURE.md")
        ],
        &File.exists?/1
      )

    if legacy && old && not anchor?(old, legacy),
      do: ["#{id} names the old section ##{legacy}, which #{Path.basename(old)} does not have"],
      else: []
  end

  defp badge_problems("built", id, concept, _statuses, _gaps, docs) do
    stages = concept["stages"] || []
    proofs = stages ++ (concept["pulls"] || []) ++ (concept["releases"] || [])

    missing =
      for stage <- stages,
          not File.exists?(Path.join(docs, "evidence/stage-#{stage}.md")),
          do: "#{id} names stage #{stage}, which has no evidence"

    unproven =
      if proofs == [],
        do: ["#{id} is built and names no pull request, stage or release"],
        else: []

    unproven ++ missing ++ interim_problems(id, concept)
  end

  defp badge_problems("building", id, concept, _statuses, _gaps, docs),
    do: plan_problems(id, concept, docs, false)

  defp badge_problems("decided", id, concept, statuses, _gaps, _docs) do
    records = concept["records"] || []

    if(records == [], do: ["#{id} is decided and cites no record"], else: []) ++
      for record <- records,
          Map.get(statuses, record, "accepted") != "accepted",
          do: "#{id} is decided, but #{record} is #{statuses[record]}"
  end

  defp badge_problems(badge, id, concept, _statuses, _gaps, docs) when badge in ~w(planned idea),
    do: plan_problems(id, concept, docs, true)

  defp badge_problems("open", id, concept, _statuses, gaps, _docs) do
    cited = concept["gaps"] || []

    if(cited == [], do: ["#{id} is open and cites no gap"], else: []) ++
      for gap <- cited, gap not in gaps, do: "#{id} cites #{gap}, which ADR.md does not hold"
  end

  # Interim names how what runs departs from the target, so it cites the record that says so.
  defp interim_problems(id, concept) do
    if concept["interim"] && (concept["records"] || []) == [],
      do: ["#{id} is interim and cites no record that names how"],
      else: []
  end

  defp plan_problems(id, concept, docs, roadmap?) do
    plans = concept["plans"] || []
    roadmap = if roadmap?, do: concept["roadmap"], else: nil

    missing =
      for plan <- plans,
          not File.exists?(Path.join([docs, "plans", plan])),
          do: "#{id} names the plan #{plan}, which does not exist"

    anchor =
      if roadmap && not anchor?(Path.join(docs, "ROADMAP.md"), roadmap),
        do: ["#{id} names ROADMAP.md##{roadmap}, which has no such heading"],
        else: []

    none =
      if plans == [] and roadmap == nil,
        do: [
          "#{id} is #{concept["badge"]} and names no plan#{if roadmap?, do: " or ROADMAP section"}"
        ],
        else: []

    none ++ missing ++ anchor
  end

  # A page shows its badge on a line of its own: **Maturity:** Built.
  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp page_problems(page, concept) do
    case File.read(page) do
      {:ok, text} ->
        expected = label(concept["badge"])

        case Regex.run(~r/^\*\*Maturity:\*\* \[?(\w+)/m, text) do
          [_, ^expected] -> []
          [_, other] -> ["#{page} shows #{other}, and maturity.yml says #{expected}"]
          nil -> ["#{page} shows no Maturity line"]
        end

      {:error, _reason} ->
        ["#{page} does not exist"]
    end
  end

  # Status lives in the plans and ROADMAP; a page names a stage only inside a link. The old
  # document, kept while the areas are rewritten, is left out.
  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp stages_named(root) do
    for page <- root |> Path.join("**/*.md") |> Path.wildcard() |> Enum.sort(),
        Path.basename(page) != "ARCHITECTURE-legacy.md",
        text = page |> File.read!() |> String.replace(~r/\[[^\]]*\]\([^)]*\)/, ""),
        text =~ ~r/\bStage \d+/,
        do: "#{page} names a stage outside a link"
  end

  # Each record's status: D-24 on from its file's front matter, D-01 to D-23 from ADR.md, where a
  # record with no status line is accepted.
  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp statuses(repo) do
    files =
      for file <- Path.wildcard(Path.join(repo, "docs/adr/[0-9]*.md")),
          [_, number] <- [Regex.run(~r/(\d{4})-/, Path.basename(file))],
          into: %{} do
        status =
          case Regex.run(~r/^status:\s*(.+)$/m, File.read!(file)) do
            [_, status] -> status |> String.trim() |> String.split() |> hd()
            nil -> "unknown"
          end

        {"D-#{String.to_integer(number)}", status}
      end

    adr = File.read!(Path.join(repo, "docs/ADR.md"))

    early =
      for [_, number, body] <- Regex.scan(~r/<a id="d-(\d+)"><\/a>(.*?)(?=<a id="d-|\z)/s, adr),
          into: %{} do
        status =
          case Regex.run(~r/\*Status:\s*([a-z]+)/, body) do
            [_, status] -> status
            nil -> "accepted"
          end

        {"D-#{String.pad_leading(number, 2, "0")}", status}
      end

    Map.merge(early, files)
  end

  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp gaps(repo) do
    ~r/<a id="g-(\d+)"><\/a>/
    |> Regex.scan(File.read!(Path.join(repo, "docs/ADR.md")), capture: :all_but_first)
    |> Enum.map(fn [n] -> "G-#{n}" end)
  end

  @doc "Whether a Markdown page has a heading whose GitHub anchor is `anchor`."
  @spec anchor?(Path.t(), String.t()) :: boolean()
  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  def anchor?(page, anchor) do
    page
    |> File.read!()
    |> then(&Regex.scan(~r/^#+\s+(.+)$/m, &1, capture: :all_but_first))
    |> Enum.any?(fn [heading] -> slug(heading) == anchor end)
  end

  @doc "GitHub's anchor for a heading."
  @spec slug(String.t()) :: String.t()
  def slug(heading) do
    heading
    |> String.downcase()
    |> String.replace(~r/[^\p{L}\p{N}\s_-]/u, "")
    |> String.replace(" ", "-")
  end
end
