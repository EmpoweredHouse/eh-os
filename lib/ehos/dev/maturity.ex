defmodule Ehos.Dev.Maturity do
  @moduledoc """
  How real each concept of the architecture is (D-106), from `docs/architecture/maturity.yml`, held
  to the repository: a badge names what makes it true, and the pages show what the file says.

  | Badge | What it must name |
  | --- | --- |
  | built | a merged pull request, a stage's evidence or a release; `interim` also a record |
  | building | the plan whose step is under way |
  | decided | records, each one accepted |
  | planned, idea | a plan or a ROADMAP section |
  | open | gaps that `docs/ADR.md` holds and has not closed |

  A concept's page shows its badge on its Maturity line and its area page's table shows it too;
  every page under an area's directory has an entry; every page under `docs/architecture/` names a
  stage only inside a link, so status stays in the plans and ROADMAP. A pull request's number is
  not looked up: `mix check` reads nothing from the network.
  """

  @file_path "docs/architecture/maturity.yml"
  @badges ~w(built building decided planned idea open)
  @labels %{
    "built" => "Built",
    "building" => "Building",
    "decided" => "Decided",
    "planned" => "Planned",
    "idea" => "Idea",
    "open" => "Open"
  }
  @lists ~w(records stages pulls releases plans gaps)
  @name ~r/^[a-z][a-z0-9-]*$/

  @doc "The file the badges are kept in."
  @spec path() :: Path.t()
  def path, do: @file_path

  @doc "The badges, from most to least real."
  @spec badges() :: [String.t()]
  def badges, do: @badges

  @doc "A badge as a page shows it."
  @spec label(String.t()) :: String.t() | nil
  def label(badge), do: Map.get(@labels, badge)

  @doc """
  The file's areas and concepts. A file with anchors or aliases is refused before it is read:
  YamlElixir resolves an alias to a list wrongly.
  """
  @spec read(Path.t()) :: {:ok, map()} | {:error, String.t()}
  # This repository's file, or a test's copy, never a path from a request.
  # sobelow_skip ["Traversal.FileModule"]
  def read(file \\ @file_path) do
    with {:ok, text} <- File.read(file),
         false <- aliased?(text),
         {:ok, %{"concepts" => concepts, "areas" => areas} = yaml}
         when is_map(concepts) and is_map(areas) <- YamlElixir.read_from_string(text) do
      {:ok, yaml}
    else
      {:error, %YamlElixir.ParsingError{} = error} ->
        {:error, "#{file} is not YAML: #{Exception.message(error)}"}

      {:error, reason} ->
        {:error, "#{file} cannot be read: #{inspect(reason)}"}

      true ->
        {:error, "#{file} uses a YAML anchor or alias, which this file may not"}

      _other ->
        {:error, "#{file} has no mapping of areas and of concepts"}
    end
  end

  # An anchor (&name) or an alias (*name) where YAML reads one: at the start of a value, after an
  # indicator, outside comments and quoted text, whatever the name starts with.
  defp aliased?(text) do
    text
    |> String.split("\n")
    |> Enum.map(fn line ->
      line
      |> String.replace(~r/"(?:[^"\\]|\\.)*"|'(?:[^']|'')*'/, "\"\"")
      |> String.replace(~r/(?:^|\s)#.*$/, "")
    end)
    |> Enum.any?(&(&1 =~ ~r/(?:^|[\s:\[\]{},-])[&*][^\s,\[\]{}]/))
  end

  @doc """
  What the badges get wrong, for the repository at `repo` (a test's copy in tests): an entry of the
  wrong shape, a badge that names nothing that makes it true, a record that is not accepted, a gap
  that is closed or absent, a page that shows another badge or has no entry, or a page that names
  a stage outside a link.
  """
  @spec problems(map(), Path.t()) :: [String.t()]
  def problems(yaml, repo \\ ".") do
    docs = repo |> Path.join("docs") |> Path.relative_to_cwd()
    root = Path.join(docs, "architecture")
    areas = yaml["areas"]
    concepts = Enum.sort(yaml["concepts"])

    {areas, bad_areas} =
      Enum.split_with(areas, fn {area, _title} -> is_binary(area) and area =~ @name end)

    areas = Map.new(areas)

    {shaped, misshapen} =
      Enum.split_with(concepts, fn {id, concept} -> shape(id, concept, areas) == [] end)

    context = %{
      statuses: statuses(docs),
      gaps: gaps(docs),
      docs: docs,
      anchors: anchors_of(docs)
    }

    Enum.concat([
      Enum.map(bad_areas, fn {area, _title} -> "#{inspect(area)} is not an area's name" end),
      Enum.flat_map(misshapen, fn {id, concept} -> shape(id, concept, areas) end),
      Enum.flat_map(shaped, fn {id, concept} -> concept_problems(id, concept, context) end),
      Enum.flat_map(shaped, fn {id, concept} ->
        page_problems(page(root, id, concept), concept)
      end),
      area_problems(root, areas, Map.new(shaped)),
      orphans(root, areas, yaml["concepts"]),
      stages_named(docs, root)
    ])
  end

  defp page(root, id, concept), do: Path.join([root, concept["area"], id <> ".md"])

  # An id and an area are names, not paths, and each list holds names.
  defp shape(id, concept, areas) do
    cond do
      not (is_binary(id) and id =~ @name) ->
        ["#{inspect(id)} is not a concept's name: lowercase letters, digits and hyphens"]

      not is_map(concept) ->
        ["#{id} is not a mapping"]

      not Map.has_key?(areas, concept["area"]) ->
        ["#{id} is in the area #{inspect(concept["area"])}, which areas: does not list"]

      not Map.has_key?(@labels, concept["badge"]) ->
        [
          "#{id} has the badge #{inspect(concept["badge"])}, which is none of #{Enum.join(@badges, ", ")}"
        ]

      true ->
        list_problems(id, concept)
    end
  end

  defp list_problems(id, concept) do
    lists =
      for field <- @lists,
          value = concept[field],
          not (is_list(value) and Enum.all?(value, &(is_binary(&1) or is_integer(&1)))),
          do: "#{id}'s #{field} is not a list"

    names =
      for {field, pattern} <- [
            {"stages", ~r/^\d+$/},
            {"pulls", ~r/^\d+$/},
            {"plans", ~r/^[a-z0-9][a-z0-9._-]*\.md$/}
          ],
          is_list(concept[field]),
          value <- concept[field],
          # Anything else in the list is reported by the check above.
          is_binary(value) or is_integer(value),
          not (to_string(value) =~ pattern),
          do:
            "#{id}'s #{field} holds #{inspect(value)}, which is not a #{String.trim_trailing(field, "s")}'s name"

    strings =
      for field <- ~w(roadmap legacy),
          Map.has_key?(concept, field),
          not (is_binary(concept[field]) and concept[field] =~ ~r/^[a-z0-9][a-z0-9-]*$/),
          do: "#{id}'s #{field} is not an anchor"

    flags =
      for field <- ~w(interim),
          Map.has_key?(concept, field),
          not is_boolean(concept[field]),
          do: "#{id}'s #{field} is not true or false"

    lists ++ names ++ strings ++ flags
  end

  defp concept_problems(id, concept, context) do
    unknown =
      for record <- concept["records"] || [],
          not Map.has_key?(context.statuses, record),
          do: "#{id} cites #{record}, which no record holds"

    cited_gaps =
      for gap <- concept["gaps"] || [],
          problem = gap_problem(gap, context.gaps),
          do: "#{id} cites #{gap}, which #{problem}"

    unknown ++
      cited_gaps ++
      legacy_problems(id, concept, context) ++
      badge_problems(concept["badge"], id, concept, context)
  end

  defp gap_problem(gap, gaps) do
    case Map.fetch(gaps, gap) do
      {:ok, :open} -> nil
      {:ok, :closed} -> "ADR.md has closed"
      :error -> "ADR.md does not hold"
    end
  end

  # The section of the old document that still holds the concept's material, while it is kept.
  defp legacy_problems(id, concept, context) do
    with legacy when is_binary(legacy) <- concept["legacy"],
         {old, anchors} <- context.anchors.legacy,
         false <- MapSet.member?(anchors, legacy) do
      ["#{id} names the old section ##{legacy}, which #{Path.basename(old)} does not have"]
    else
      _held -> []
    end
  end

  defp badge_problems("built", id, concept, context) do
    stages = concept["stages"] || []

    missing =
      for stage <- stages,
          not File.exists?(Path.join(context.docs, "evidence/stage-#{stage}.md")),
          do: "#{id} names stage #{stage}, which has no evidence"

    unproven =
      if stages ++ (concept["pulls"] || []) ++ (concept["releases"] || []) == [],
        do: ["#{id} is built and names no pull request, stage or release"],
        else: []

    unproven ++ missing ++ interim_problems(id, concept)
  end

  defp badge_problems("building", id, concept, context),
    do: plan_problems(id, concept, context, false)

  defp badge_problems("decided", id, concept, context) do
    records = concept["records"] || []

    if(records == [], do: ["#{id} is decided and cites no record"], else: []) ++
      for record <- records,
          status = context.statuses[record],
          status != nil and status != "accepted",
          do: "#{id} is decided, but #{record} is #{status}"
  end

  # Planned is described by a plan, ROADMAP or a proposed record; Idea only by a plan or ROADMAP.
  defp badge_problems("planned", id, concept, context) do
    proposed? = Enum.any?(concept["records"] || [], &(context.statuses[&1] == "proposed"))
    if proposed?, do: [], else: plan_problems(id, concept, context, true)
  end

  defp badge_problems("idea", id, concept, context), do: plan_problems(id, concept, context, true)

  defp badge_problems("open", id, concept, _context) do
    if (concept["gaps"] || []) == [], do: ["#{id} is open and cites no gap"], else: []
  end

  # Interim names how what runs departs from the target, so it cites the record that says so.
  defp interim_problems(id, concept) do
    if concept["interim"] && (concept["records"] || []) == [],
      do: ["#{id} is interim and cites no record that names how"],
      else: []
  end

  defp plan_problems(id, concept, context, roadmap?) do
    plans = concept["plans"] || []
    roadmap = if roadmap?, do: concept["roadmap"], else: nil

    missing =
      for plan <- plans,
          not File.exists?(Path.join([context.docs, "plans", to_string(plan)])),
          do: "#{id} names the plan #{plan}, which does not exist"

    anchor =
      if is_binary(roadmap) and not MapSet.member?(context.anchors.roadmap, roadmap),
        do: ["#{id} names ROADMAP.md##{roadmap}, which has no such heading"],
        else: []

    none =
      if plans == [] and roadmap == nil, do: [unnamed(id, concept["badge"], roadmap?)], else: []

    none ++ missing ++ anchor
  end

  defp unnamed(id, "planned", _roadmap?),
    do: "#{id} is planned and names no plan or ROADMAP section or proposed record"

  defp unnamed(id, badge, true), do: "#{id} is #{badge} and names no plan or ROADMAP section"
  defp unnamed(id, badge, false), do: "#{id} is #{badge} and names no plan"

  # A page shows its badge on a line of its own: **Maturity:** Built.
  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp page_problems(page, concept) do
    expected = label(concept["badge"])

    case File.read(page) do
      {:ok, text} ->
        case Regex.run(~r/^\*\*Maturity:\*\* \[?(\w+)[^\n]*/m, text) do
          [line, ^expected] -> detail_problems(page, line, text, concept)
          [_, other] -> ["#{page} shows #{other}, and maturity.yml says #{expected}"]
          nil -> ["#{page} shows no Maturity line"]
        end

      {:error, _reason} ->
        ["#{page} does not exist"]
    end
  end

  # The Maturity line says interim when the file does, and a page lists the gaps the file cites.
  defp detail_problems(page, line, text, concept) do
    interim =
      if line =~ ~r/\binterim\b/ != (concept["interim"] == true),
        do: ["#{page} and maturity.yml disagree on whether it is interim"],
        else: []

    shown = ~r/\bG-\d+\b/ |> Regex.scan(text) |> List.flatten() |> MapSet.new()

    gaps =
      for gap <- concept["gaps"] || [],
          not MapSet.member?(shown, gap),
          do: "#{page} does not show #{gap}, which maturity.yml cites"

    interim ++ gaps
  end

  # An area page's table shows each of its concepts with the file's badge:
  # | [Title](area/id.md) | Built |
  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp area_problems(root, areas, concepts) do
    for {area, _title} <- Enum.sort(areas),
        page = Path.join(root, area <> ".md"),
        File.exists?(page),
        row = ~r/^\| \[[^\]]*\]\(#{Regex.escape(area)}\/([a-z0-9-]+)\.md\) \| (\w+) \|$/m,
        [_, id, shown] <- Regex.scan(row, File.read!(page)),
        problem = row_problem(page, id, shown, concepts[id]),
        do: problem
  end

  defp row_problem(page, id, _shown, nil), do: "#{page} lists #{id}, which maturity.yml does not"

  defp row_problem(page, id, shown, concept) do
    expected = label(concept["badge"])

    if shown == expected,
      do: nil,
      else: "#{page} shows #{id} as #{shown}, and maturity.yml says #{expected}"
  end

  # Every page under an area's directory is a concept the file holds.
  defp orphans(root, areas, concepts) do
    for {area, _title} <- Enum.sort(areas),
        page <- root |> Path.join(area) |> Path.join("*.md") |> Path.wildcard() |> Enum.sort(),
        id = Path.basename(page, ".md"),
        not (is_map(concepts[id]) and concepts[id]["area"] == area),
        do: "#{page} has no entry in maturity.yml"
  end

  # Status lives in the plans and ROADMAP: a page names a stage only inside a link, inline or by
  # reference: the top page and every page under docs/architecture/. The old document, kept while
  # the areas are rewritten, is left out.
  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp stages_named(docs, root) do
    legacy = Path.join(root, "ARCHITECTURE-legacy.md")

    pages =
      Path.wildcard(Path.join(docs, "ARCHITECTURE.md")) ++
        Path.wildcard(Path.join(root, "**/*.md"))

    for page <- Enum.sort(pages),
        page != legacy,
        text =
          page
          |> File.read!()
          |> String.replace(~r/\[[^\]]*\]\([^)]*\)/, "")
          |> String.replace(~r/\[[^\]]*\]\[[^\]]*\]/, "")
          |> String.replace(~r/^\s{0,3}\[[^\]]+\]:\s*\S+.*$/m, "")
          |> String.replace(~r/\[[^\]]*\]/, ""),
        text =~ ~r/\bstages?[ -]\d+/i,
        do: "#{page} names a stage outside a link"
  end

  # Each record's status: D-24 on from its file's front matter, D-01 to D-23 from ADR.md, where a
  # record with no status line is accepted, and one marked superseded is superseded.
  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp statuses(docs) do
    files =
      for file <- Path.wildcard(Path.join(docs, "adr/[0-9]*.md")),
          [_, number] <- [Regex.run(~r/^(\d{4})-/, Path.basename(file))],
          into: %{} do
        status =
          case Regex.run(~r/^status:[ \t]*(\S+)/m, File.read!(file)) do
            [_, status] -> String.downcase(status)
            nil -> "unknown"
          end

        {"D-#{String.to_integer(number)}", status}
      end

    adr = File.read!(Path.join(docs, "ADR.md"))

    early =
      for [_, number, body] <- Regex.scan(~r/<a id="d-(\d+)"><\/a>(.*?)(?=<a id="d-|\z)/s, adr),
          into: %{} do
        {"D-#{number |> String.to_integer() |> Integer.to_string() |> String.pad_leading(2, "0")}",
         early_status(body)}
      end

    Map.merge(early, files)
  end

  defp early_status(body) do
    cond do
      match = Regex.run(~r/\*Status:\s*([A-Za-z]+)/, body) ->
        match |> Enum.at(1) |> String.downcase()

      body =~ ~r/\*Superseded\b/ ->
        "superseded"

      true ->
        "accepted"
    end
  end

  # Each gap in ADR.md, and whether it is struck through as closed.
  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp gaps(docs) do
    for [_, number, rest] <-
          Regex.scan(~r/<a id="g-(\d+)"><\/a>([^\n]*)/, File.read!(Path.join(docs, "ADR.md"))),
        into: %{} do
      # A closed gap's id is struck through, as in `~~[G-4](#g-4)~~ | ~~Title.~~ Closed by ...`.
      state =
        if rest =~ ~r/^\s*~~/ or rest =~ ~r/^\s*(?:G-\d+\s*)?\|\s*~~/, do: :closed, else: :open

      {"G-#{number}", state}
    end
  end

  defp anchors_of(docs) do
    legacy =
      Enum.find(
        [
          Path.join(docs, "architecture/ARCHITECTURE-legacy.md"),
          Path.join(docs, "ARCHITECTURE.md")
        ],
        &File.exists?/1
      )

    roadmap = Path.join(docs, "ROADMAP.md")

    %{
      legacy: if(legacy, do: {legacy, anchors(legacy)}),
      roadmap: if(File.exists?(roadmap), do: anchors(roadmap), else: MapSet.new())
    }
  end

  @doc """
  The anchors GitHub gives a Markdown page's headings: outside fenced code, with a heading's links
  reduced to their text, a closing run of `#` dropped, and `-1`, `-2` added to a repeated one.
  """
  @spec anchors(Path.t()) :: MapSet.t(String.t())
  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  def anchors(page) do
    page
    |> File.read!()
    |> String.split("\n")
    |> Enum.reduce({false, []}, &heading/2)
    |> elem(1)
    |> Enum.reverse()
    |> Enum.map_reduce(%{}, fn heading, seen ->
      base = slug(heading)
      count = Map.get(seen, base, 0)
      {if(count == 0, do: base, else: "#{base}-#{count}"), Map.put(seen, base, count + 1)}
    end)
    |> elem(0)
    |> MapSet.new()
  end

  # A fence closes only on the character that opened it, at least as long.
  defp heading(line, {fenced, headings}) do
    fence = Regex.run(~r/^\s{0,3}(`{3,}|~{3,})/, line)

    cond do
      fenced == false and fence != nil ->
        {Enum.at(fence, 1), headings}

      fenced != false and fence != nil and closes?(Enum.at(fence, 1), fenced) ->
        {false, headings}

      fenced != false ->
        {fenced, headings}

      match = Regex.run(~r/^\#{1,6}[ \t]+(.+?)[ \t]*#*[ \t]*$/, line) ->
        {fenced, [Enum.at(match, 1) | headings]}

      true ->
        {fenced, headings}
    end
  end

  defp closes?(fence, opened),
    do: String.first(fence) == String.first(opened) and byte_size(fence) >= byte_size(opened)

  @doc "GitHub's anchor for a heading's text."
  @spec slug(String.t()) :: String.t()
  def slug(heading) do
    heading
    |> String.replace(~r/\[([^\]]*)\]\([^)]*\)/, "\\1")
    |> String.downcase()
    |> String.replace(~r/[^\p{L}\p{N}\s_-]/u, "")
    |> String.replace(" ", "-")
  end
end
