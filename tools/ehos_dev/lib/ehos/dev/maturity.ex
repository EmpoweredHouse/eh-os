defmodule Ehos.Dev.Maturity do
  @moduledoc """
  Reads how real each concept of the architecture is (D-106) from `docs/architecture/maturity.yml`,
  holds it to the repository and writes it into the pages: a badge names what makes it true, and
  the pages show what the file says.

  | Badge | What it must name |
  | --- | --- |
  | built | a merged pull request, a stage's evidence or a release; `interim` also a record |
  | building | the plan whose step is under way |
  | decided | records, each one accepted |
  | planned | a plan, a ROADMAP section or a proposed record |
  | idea | a plan or a ROADMAP section |
  | open | gaps that `docs/ADR.md` holds and has not closed |

  A concept is written once, here. Its page's Maturity, Records and Known gaps lines and its area
  page's table of concepts are generated regions, each a pair of comments on lines of their own with
  what `write/2` writes between them:

      <!-- generated: concept <id> -->
      ...
      <!-- /generated -->

  A concept page holds `concept <its id>` once and an area page `area <its name>` once, outside
  fenced or indented code. A region that cannot be read (an opener sharing its line, a closer with
  no opener, a region left open or running into fenced code, another page's region) is refused,
  not skipped: a page whose region is never filled would pass while showing stale facts. So is a Maturity,
  Records, Known gaps or Gaps line written by hand outside a concept page's region. The prose
  around a region is never touched.

  Every accepted record and every open gap is cited by some concept, unless the record's row in
  `docs/adr/README.md` says `Not architecture` in its Area column. No mapping in the file holds a
  key twice; every directory and page beside the areas' is an area the file lists. Every page under
  an area's directory has an entry; every page under `docs/architecture/` names a stage only inside
  a link, so status stays in the plans and ROADMAP. A pull request's number is not looked up: `mix
  check` reads nothing from the network.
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
  @keys ~w(area title badge interim roadmap) ++ @lists
  @name ~r/\A[a-z][a-z0-9-]*\z/
  # The file is about 10 KB, opens about 120 brackets and nests four levels. The parser's time
  # grows with the square of the depth, so bounds checked before it parses keep a hostile file from
  # costing more than a moment: the size and the brackets before any scan, the depth while yamerl's
  # scanner reads block collections, which it reports as it goes.
  @max_bytes 65_536
  @max_brackets 1_024
  @max_depth 32
  @repository "https://github.com/EmpoweredHouse/eh-os"
  @exempt "Not architecture"
  @hand ~r/\A {0,3}\*\*(Maturity|Records|Known gaps|Gaps):\*\*/

  @doc "The file the badges are kept in."
  @spec path() :: Path.t()
  def path, do: Ehos.Dev.path(@file_path)

  @doc "The badges, from most to least real."
  @spec badges() :: [String.t()]
  def badges, do: @badges

  @doc "A badge as a page shows it."
  @spec label(String.t()) :: String.t() | nil
  def label(badge), do: Map.get(@labels, badge)

  @doc """
  The file's areas and concepts, with the concepts' ids in the order the file lists them under
  `:order`, which an area page's table follows. A file with anchors or aliases is refused before it
  is read: YamlElixir resolves an alias to a list wrongly. So is a key a mapping holds twice, at any
  level: YamlElixir keeps one of them without a word.
  """
  @spec read(Path.t()) :: {:ok, map()} | {:error, String.t()}
  # This repository's file, or a test's copy, never a path from a request.
  # sobelow_skip ["Traversal.FileModule"]
  def read(file \\ path()) do
    with {:ok, text} <- File.read(file),
         :ok <- bounded(text),
         :ok <- scan(text),
         {:ok, %{"concepts" => concepts, "areas" => areas} = yaml}
         when is_map(concepts) and is_map(areas) <- YamlElixir.read_from_string(text),
         {:ok, pairs} <- YamlElixir.read_from_string(text, maps_as_keywords: true),
         [] <- repeated(pairs, []) do
      {:ok, Map.put(yaml, :order, order(pairs))}
    else
      {:error, %YamlElixir.ParsingError{} = error} ->
        {:error, "#{file} is not YAML: #{Exception.message(error)}"}

      {:error, reason} ->
        {:error, "#{file} cannot be read: #{inspect(reason)}"}

      :aliased ->
        {:error, "#{file} uses a YAML anchor or alias, which this file may not"}

      {:too_large, size} ->
        {:error, "#{file} is #{size} bytes, more than the #{@max_bytes} this file may be"}

      :too_deep ->
        {:error, "#{file} nests deeper than the #{@max_depth} levels this file may"}

      :too_many_brackets ->
        {:error,
         "#{file} opens more than #{@max_brackets} brackets, which this file has no need for"}

      [key | _others] when is_binary(key) ->
        {:error, "#{file} has the key #{key} twice; YAML would keep one of them without a word"}

      _other ->
        {:error, "#{file} has no mapping of areas and of concepts"}
    end
  end

  # Read with `maps_as_keywords`, a mapping is a list of pairs, its keys repeated as written and in
  # the reverse of the file's order.
  defp order(pairs) do
    case List.keyfind(pairs, "concepts", 0) do
      {"concepts", concepts} when is_list(concepts) ->
        concepts |> Enum.reverse() |> Enum.map(fn {id, _concept} -> id end)

      _other ->
        []
    end
  end

  defp bounded(text) when byte_size(text) > @max_bytes, do: {:too_large, byte_size(text)}

  defp bounded(text) do
    # Every opening bracket counts, quoted or not: a closing one cannot hide a level from the bound.
    opened = text |> :binary.matches(["[", "{"]) |> length()
    if opened > @max_brackets, do: :too_many_brackets, else: :ok
  end

  # The first key a mapping holds twice, by its path from the top. The path is kept reversed, so a
  # deep mapping shares it rather than copying it at each level.
  defp repeated(value, path) when is_list(value) do
    if value != [] and Enum.all?(value, &match?({_key, _value}, &1)),
      do: repeated_key(value, path),
      else: value |> Enum.with_index() |> first(fn {item, i} -> repeated(item, [i | path]) end)
  end

  defp repeated(_scalar, _path), do: []

  # The pairs come in the reverse of the file's order; the first repeat is named as the file has it.
  defp repeated_key(pairs, path) do
    pairs = Enum.reverse(pairs)
    keys = Enum.map(pairs, &elem(&1, 0))

    case keys -- Enum.uniq(keys) do
      [key | _others] -> [[key | path] |> Enum.reverse() |> Enum.map_join(".", &key_name/1)]
      [] -> first(pairs, fn {key, item} -> repeated(item, [key | path]) end)
    end
  end

  # A key that is not a scalar, such as a mapping used as a key, comes as the parser's own nodes.
  defp key_name(key) when is_binary(key) or is_number(key) or is_atom(key), do: to_string(key)
  defp key_name(_key), do: "(complex key)"

  defp first(items, find) do
    Enum.find_value(items, [], fn item ->
      case find.(item) do
        [] -> nil
        found -> found
      end
    end)
  end

  # An anchor (&name) or an alias (*name) where YAML reads one, and a collection nested deeper than
  # the bound, as yamerl's own scanner finds them: never in a comment or a quoted string, always
  # after a plain scalar's quote. The scan stops at the first. A text yamerl cannot scan is left to
  # the parse that follows, which says why.
  defp scan(text) do
    depth = :counters.new(1, [])

    found = fn token ->
      case elem(token, 0) do
        kind when kind in [:yamerl_anchor, :yamerl_alias] -> throw(:aliased)
        :yamerl_collection_start -> deeper(depth)
        :yamerl_collection_end -> :counters.sub(depth, 1, 1)
        _other -> :ok
      end
    end

    try do
      _state = :yamerl_parser.string(text, token_fun: found)
      :ok
    catch
      :throw, found when found in [:aliased, :too_deep] -> found
      :throw, {:yamerl_exception, _errors} -> :ok
    end
  end

  defp deeper(depth) do
    :counters.add(depth, 1, 1)
    if :counters.get(depth, 1) > @max_depth, do: throw(:too_deep), else: :ok
  end

  @doc """
  What the badges get wrong, for the repository at `repo` (a test's copy in tests): an entry of the
  wrong shape, a badge that names nothing that makes it true, a record that is not accepted, a gap
  that is closed or absent, a page whose generated region is missing, malformed or stale or that
  repeats a line the region writes, a page with no entry, a directory or page that is no area, an
  accepted record or an open gap no concept cites, or a page that names a stage outside a link.
  """
  @spec problems(map(), Path.t()) :: [String.t()]
  def problems(yaml, repo \\ Ehos.Dev.path(".")), do: check(yaml, repo, false)

  @doc """
  Writes every concept page and area page whose generated region differs from `yaml`, leaving a
  page that cannot be read as it is, then returns `problems/2`'s list for what is now on disk.
  `mix ehos.gen.diagrams` runs it; `--check` runs `problems/2`.
  """
  @spec write(map(), Path.t()) :: [String.t()]
  def write(yaml, repo \\ Ehos.Dev.path(".")), do: check(yaml, repo, true)

  @doc """
  Every concept page and area page of the repository at `repo`, by its path, with its generated
  region written from `yaml`; and, for a page that cannot be written, why.
  """
  @spec pages(map(), Path.t()) :: {%{Path.t() => String.t()}, [String.t()]}
  def pages(yaml, repo \\ Ehos.Dev.path(".")) do
    {filled, unreadable} = fill_pages(yaml, context(yaml, repo))
    {Map.new(filled, fn {page, {_text, written}} -> {page, written} end), unreadable}
  end

  defp check(yaml, repo, write?) do
    %{docs: docs, root: root, areas: areas, shaped: shaped} = context = context(yaml, repo)
    {filled, unreadable} = fill_pages(yaml, context)

    filled = if write?, do: written(filled), else: filled

    Enum.concat([
      Enum.map(context.bad_areas, fn {area, _title} ->
        "#{inspect(area)} is not an area's name"
      end),
      Enum.flat_map(context.misshapen, fn {id, concept} -> shape(id, concept, areas) end),
      Enum.flat_map(shaped, fn {id, concept} -> concept_problems(id, concept, context) end),
      unreadable,
      stale(filled),
      coverage(shaped, context),
      orphans(root, areas, yaml["concepts"]),
      strays(root, areas),
      stages_named(docs, root)
    ])
  end

  # Each page whose region differs written again; what is on disk is then what was written.
  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp written(filled) do
    Map.new(filled, fn {page, {text, written}} ->
      if text != written, do: File.write!(page, written)
      {page, {written, written}}
    end)
  end

  # What every check reads, read once a run: the file's shapes, the records, the gaps and the
  # roadmap's anchors.
  defp context(yaml, repo) do
    split = split(yaml, repo)
    Map.merge(split, Map.put(records(split.docs), :anchors, anchors_of(split.docs)))
  end

  defp fill_pages(yaml, %{root: root, areas: areas, shaped: shaped} = context) do
    concepts = Map.new(shaped)
    listed = Enum.filter(yaml[:order] || [], &Map.has_key?(concepts, &1))
    order = listed ++ (concepts |> Map.keys() |> Enum.sort() |> Enum.reject(&(&1 in listed)))

    wanted =
      Enum.map(shaped, fn {id, concept} ->
        {page(root, id, concept), "concept #{id}", concept_region(concept, context)}
      end) ++
        Enum.map(Enum.sort(areas), fn {area, _title} ->
          {Path.join(root, area <> ".md"), "area #{area}", area_region(area, order, concepts)}
        end)

    results = for {page, name, region} <- wanted, do: {page, fill(page, name, region)}

    {for({page, {:ok, text, written}} <- results, into: %{}, do: {page, {text, written}}),
     for({_page, {:error, problems}} <- results, problem <- problems, do: problem)}
  end

  # The areas and concepts whose names and shapes can be read, and those that cannot.
  defp split(yaml, repo) do
    docs = repo |> Path.join("docs") |> Path.relative_to_cwd()

    {areas, bad_areas} =
      Enum.split_with(yaml["areas"], fn {area, _title} -> is_binary(area) and area =~ @name end)

    areas = Map.new(areas)

    {shaped, misshapen} =
      yaml["concepts"]
      |> Enum.sort()
      |> Enum.split_with(fn {id, concept} -> shape(id, concept, areas) == [] end)

    %{
      docs: docs,
      root: Path.join(docs, "architecture"),
      areas: areas,
      bad_areas: bad_areas,
      shaped: shaped,
      misshapen: misshapen
    }
  end

  defp page(root, id, concept), do: Path.join([root, concept["area"], id <> ".md"])

  defp stale(filled) do
    for {page, {text, written}} <- Enum.sort(filled),
        text != written,
        do: "#{page} differs from maturity.yml. Run `mix ehos.gen.diagrams` and commit it."
  end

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
            {"stages", ~r/\A\d{1,9}\z/},
            {"pulls", ~r/\A\d{1,9}\z/},
            {"plans", ~r/\A[a-z0-9][a-z0-9._-]*\.md\z/},
            {"releases", ~r/\A\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?\z/}
          ],
          is_list(concept[field]),
          value <- concept[field],
          # Anything else in the list is reported by the check above.
          is_binary(value) or is_integer(value),
          not (to_string(value) =~ pattern),
          do:
            "#{id}'s #{field} holds #{inspect(value)}, which is not a #{String.trim_trailing(field, "s")}'s name"

    strings =
      for field <- ~w(roadmap),
          Map.has_key?(concept, field),
          not (is_binary(concept[field]) and concept[field] =~ ~r/\A[a-z0-9][a-z0-9-]*\z/),
          do: "#{id}'s #{field} is not an anchor"

    flags =
      for field <- ~w(interim),
          Map.has_key?(concept, field),
          not is_boolean(concept[field]),
          do: "#{id}'s #{field} is not true or false"

    lists ++ names ++ strings ++ flags
  end

  # A key the file does not use is refused, so a field from before, such as the old document's
  # `legacy` section, does not linger unread.
  defp unknown_keys(id, concept) do
    for key <- concept |> Map.keys() |> Enum.sort(),
        key not in @keys,
        do: "#{id} has #{inspect(key)}, which maturity.yml does not use"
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

    title =
      if title?(concept["title"]),
        do: [],
        else: ["#{id} has no title, or one with a bar, a bracket, a backslash or a line break"]

    unknown_keys(id, concept) ++
      title ++
      unknown ++
      cited_gaps ++
      badge_problems(concept["badge"], id, concept, context)
  end

  defp gap_problem(gap, gaps) do
    case Map.fetch(gaps, gap) do
      {:ok, :open} -> nil
      {:ok, :closed} -> "ADR.md has closed"
      :error -> "ADR.md does not hold"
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

  # A concept page's region: its badge, linked to what makes it true, its records and its gaps.
  defp concept_region(concept, %{links: links, statuses: statuses}) do
    interim = if concept["interim"] == true, do: ", interim", else: ""

    maturity =
      "**Maturity:** [#{label(concept["badge"])}](#{evidence(concept, links)})#{interim} " <>
        "([what it means](../glossary.md#how-real-a-part-is))"

    records =
      line("Records", numbered(concept["records"]), fn record ->
        "[#{record}](#{record_link(record, links)})#{unaccepted(statuses[record])}"
      end)

    gaps =
      line(
        "Known gaps",
        numbered(concept["gaps"]),
        &"[#{&1}](../../ADR.md##{String.downcase(&1)})"
      )

    Enum.join([maturity | records ++ gaps], "\n\n")
  end

  # A record that decides nothing yet says so where it is cited.
  defp unaccepted(status) when status in [nil, "accepted"], do: ""
  defp unaccepted(status), do: " (#{status})"

  defp line(_name, [], _link), do: []
  defp line(name, ids, link), do: ["**#{name}:** " <> Enum.map_join(ids, ", ", link)]

  # What a badge links to: the latest stage, pull request or release for built, otherwise the
  # first plan, ROADMAP section, record or gap the file lists for it.
  defp evidence(concept, links) do
    first = fn field -> List.first(concept[field] || []) end

    concept |> targets(first) |> Enum.find(fn {_kind, target} -> target != nil end) |> link(links)
  end

  defp link({:stage, stage}, _links), do: "../../evidence/stage-#{stage}.md"
  defp link({:pull, pull}, _links), do: "#{@repository}/pull/#{pull}"
  defp link({:release, release}, _links), do: "#{@repository}/releases/tag/v#{release}"
  defp link({:record, record}, links), do: record_link(record, links)
  defp link({:gap, gap}, _links), do: "../../ADR.md##{gap |> to_string() |> String.downcase()}"
  defp link({:plan, plan}, _links), do: "../../plans/#{plan}"
  defp link({:roadmap, anchor}, _links), do: "../../ROADMAP.md##{anchor}"
  defp link(nil, _links), do: "../glossary.md#how-real-a-part-is"

  # What may show a badge, in the order it is preferred.
  defp targets(%{"badge" => "built"} = concept, _first),
    do: [
      stage: latest(concept["stages"]),
      pull: latest(concept["pulls"]),
      release: List.last(concept["releases"] || [])
    ]

  defp targets(%{"badge" => "decided"}, first), do: [record: first.("records")]
  defp targets(%{"badge" => "open"}, first), do: [gap: first.("gaps")]
  defp targets(%{"badge" => "building"}, first), do: [plan: first.("plans")]

  defp targets(%{"badge" => "idea"} = concept, first),
    do: [roadmap: concept["roadmap"], plan: first.("plans")]

  defp targets(%{"badge" => "planned"} = concept, first),
    do: [roadmap: concept["roadmap"], plan: first.("plans"), record: first.("records")]

  defp latest(nil), do: nil
  defp latest([]), do: nil
  defp latest(numbers), do: numbers |> Enum.map(&String.to_integer(to_string(&1))) |> Enum.max()

  # D-7 before D-31, G-2 before G-17.
  defp numbered(ids) do
    ids
    |> List.wrap()
    |> Enum.map(&to_string/1)
    |> Enum.uniq()
    |> Enum.sort_by(&split_number/1)
  end

  defp number(id), do: id |> split_number() |> elem(1)

  # An id's prefix and its closing number, read byte by byte from the end.
  defp split_number(id), do: split_number(id, byte_size(id))

  defp split_number(id, at) when at > 0 and binary_part(id, at - 1, 1) in ~w(0 1 2 3 4 5 6 7 8 9),
    do: split_number(id, at - 1)

  defp split_number(id, at) when at == byte_size(id), do: {id, 0}

  defp split_number(id, at),
    do: {binary_part(id, 0, at), id |> binary_part(at, byte_size(id) - at) |> String.to_integer()}

  # A record unknown to the repository is reported by concept_problems; its link leads to the index.
  defp record_link(record, links),
    do: "../../" <> Map.get(links, record, "adr/README.md#the-records")

  # A title shown in a table's cell and a link's text; concept_problems reports any other.
  defp title?(title), do: is_binary(title) and not (title =~ ~r/[|\[\]\\\r\n]/)
  defp title(concept, id), do: if(title?(concept["title"]), do: concept["title"], else: id)

  # An area page's region: its concepts, in the file's order, each with its badge.
  defp area_region(area, order, concepts) do
    rows =
      for id <- order,
          concept = concepts[id],
          concept["area"] == area,
          do: "| [#{title(concept, id)}](#{area}/#{id}.md) | #{label(concept["badge"])} |"

    Enum.join(["| Concept | Maturity |", "| --- | --- |" | rows], "\n")
  end

  # The page with its region written again, or what keeps it from being read: the region missing,
  # repeated or another page's, an opener or closer that does not stand on a line of its own, or a
  # region left open. Regions are read outside fenced or indented code only.
  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp fill(page, name, region) do
    case File.read(page) do
      {:ok, text} ->
        text_and_written(text, page, name, region)

      {:error, _reason} ->
        {:error, ["#{page} does not exist"]}
    end
  end

  defp text_and_written(text, page, name, region) do
    with {:ok, written} <- fill_text(text, page, name, region), do: {:ok, text, written}
  end

  defp fill_text(text, page, name, region) do
    state =
      text
      |> lines()
      |> Enum.with_index(1)
      |> Enum.reduce(%{out: [], open: nil, found: 0, problems: []}, fn {{line, fenced?}, number},
                                                                       state ->
        step(line, fenced?, number, state, {page, name, region})
      end)

    problems =
      Enum.uniq(Enum.reverse(state.problems)) ++
        cond do
          state.open != nil ->
            ["#{page}: the generated region at line #{state.open} is not closed"]

          state.found == 0 ->
            ["#{page} has no region `<!-- generated: #{name} -->`"]

          state.found > 1 ->
            ["#{page} holds the region for #{name} more than once"]

          true ->
            []
        end

    if problems == [],
      do: {:ok, state.out |> Enum.reverse() |> Enum.join()},
      else: {:error, problems}
  end

  # A region's own lines are dropped and written again when it opens. Fenced code is the author's,
  # so a region open across a fence is refused rather than allowed to drop it.
  defp step(line, true, _number, %{open: nil} = state, _page),
    do: %{state | out: [line | state.out]}

  defp step(_line, true, _number, state, {page, _name, _region}) do
    problem = "#{page}: the generated region at line #{state.open} runs into fenced code"
    %{state | problems: [problem | state.problems]}
  end

  defp step(line, false, number, state, {page, name, region}) do
    case {marker(line), state.open} do
      {{:opener, opened}, nil} ->
        open(line, opened, number, state, {page, name, region})

      {:closer, open} when open != nil ->
        %{state | open: nil, out: [line | state.out]}

      {nil, nil} ->
        if String.starts_with?(name, "concept ") and line =~ @hand,
          do: refuse(state, "#{page}:#{number} holds a line its generated region writes"),
          else: %{state | out: [line | state.out]}

      {nil, _open} ->
        state

      _misplaced ->
        refuse(
          state,
          "#{page}:#{number} holds #{inspect(String.trim(line))}; a generated region's opener " <>
            "and closer each stand on a line of their own, in order"
        )
    end
  end

  defp refuse(state, problem), do: %{state | problems: [problem | state.problems]}

  # A line that is an opener, `{:opener, name}`, or a closer, read without a regex that could
  # backtrack on a long line; another line that names a region is `:misplaced`.
  defp marker(line) do
    # Indented four spaces or a tab, Markdown shows it as code.
    if line =~ ~r/\A(?: {4}| {0,3}\t)/,
      do: nil,
      else: line |> String.trim() |> comment() |> read_marker(line)
  end

  defp read_marker(nil, line), do: misplaced(line)

  defp read_marker(inner, line) do
    cond do
      # An opener and a closer, or two comments, on one line.
      String.contains?(inner, ["<!--", "-->"]) ->
        misplaced(line)

      String.starts_with?(inner, "generated:") ->
        {:opener, inner |> binary_part(10, byte_size(inner) - 10) |> String.trim()}

      inner == "/generated" ->
        :closer

      true ->
        misplaced(line)
    end
  end

  defp misplaced(line), do: if(line =~ ~r/<!--\s*\/?\s*generated\b/, do: :misplaced)

  # The text inside an HTML comment that is the whole of a trimmed line, trimmed, or nil.
  defp comment("<!--" <> rest = text) when byte_size(text) >= 7 do
    if String.ends_with?(rest, "-->"),
      do: rest |> binary_part(0, byte_size(rest) - 3) |> String.trim()
  end

  defp comment(_text), do: nil

  defp open(line, name, number, state, {_page, name, region}) do
    newline = if String.ends_with?(line, "\r\n"), do: "\r\n", else: "\n"
    written = String.replace(region, "\n", newline) <> newline <> newline

    %{state | open: number, found: state.found + 1, out: [written, newline, line | state.out]}
  end

  defp open(_line, other, number, state, {page, name, _region}) do
    problem = "#{page}:#{number} opens a region for #{inspect(other)}; this page's is #{name}"
    %{refuse(state, problem) | open: number}
  end

  # Each line with its newline, and whether it is inside a fenced code block, the fences included:
  # a fence opens with three or more backticks or tildes indented at most three spaces, and closes
  # only on the same character, at least as long, with nothing after it.
  defp lines(text) do
    text
    |> String.split(~r/(?<=\n)/)
    |> Enum.reject(&(&1 == ""))
    |> Enum.map_reduce(nil, fn line, open ->
      fence = Regex.run(~r/\A {0,3}(`{3,}|~{3,})(.*?)\n?\z/s, line, capture: :all_but_first)

      case {open, fence} do
        {nil, nil} ->
          {{line, false}, nil}

        {nil, [mark, _info]} ->
          {{line, true}, mark}

        {open, nil} ->
          {{line, true}, open}

        {open, [mark, rest]} ->
          {{line, true}, if(closes?(mark, open) and String.trim(rest) == "", do: nil, else: open)}
      end
    end)
    |> elem(0)
  end

  # Every accepted record and every open gap is cited by a concept, and a record marked as not
  # architecture is cited by none.
  defp coverage(shaped, context) do
    cited = fn field ->
      shaped |> Enum.flat_map(fn {_id, concept} -> concept[field] || [] end) |> MapSet.new()
    end

    records = cited.("records")
    gaps = cited.("gaps")
    exempt = exempt(context.docs)

    uncited_gaps =
      for {gap, :open} <- Enum.sort_by(context.gaps, fn {gap, _} -> number(gap) end),
          not MapSet.member?(gaps, gap),
          do: "#{gap} is open in ADR.md, and no concept in maturity.yml cites it"

    uncited_records =
      for {record, "accepted"} <-
            Enum.sort_by(context.statuses, fn {record, _} -> number(record) end),
          not MapSet.member?(records, record),
          not MapSet.member?(exempt, record),
          do:
            "#{record} is accepted, and no concept in maturity.yml cites it nor does " <>
              "adr/README.md mark it #{@exempt}"

    cited_exempt =
      for record <- Enum.sort_by(exempt, &number/1),
          MapSet.member?(records, record),
          do:
            "#{record} is marked #{@exempt} in adr/README.md, and a concept in maturity.yml cites it"

    uncited_gaps ++ uncited_records ++ cited_exempt
  end

  # The records whose row in the index says, in its Area column, that it is not architecture.
  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp exempt(docs) do
    case File.read(Path.join(docs, "adr/README.md")) do
      {:ok, text} ->
        for [_, record, area] <- Regex.scan(~r/^\| \[(D-\d+)\]\([^)\n]*\) \|([^|\n]*)\|/m, text),
            String.trim(area) == @exempt,
            into: MapSet.new(),
            do: record

      {:error, _reason} ->
        MapSet.new()
    end
  end

  # Every page under an area's directory is a concept the file holds.
  defp orphans(root, areas, concepts) do
    for {area, _title} <- Enum.sort(areas),
        page <- root |> Path.join(area) |> Path.join("*.md") |> Path.wildcard() |> Enum.sort(),
        id = Path.basename(page, ".md"),
        not (is_map(concepts[id]) and concepts[id]["area"] == area),
        do: "#{page} has no entry in maturity.yml"
  end

  # A directory or a page beside the areas' that no area of the file is, whose regions nothing
  # would write.
  defp strays(root, areas) do
    known = Map.keys(areas) ++ ~w(diagrams img glossary)

    for path <- root |> Path.join("*") |> Path.wildcard() |> Enum.sort(),
        name = Path.basename(path, ".md"),
        File.dir?(path) or Path.extname(path) == ".md",
        name not in known,
        do: "#{path} is no area maturity.yml lists"
  end

  # Status lives in the plans and ROADMAP, so the top page and every page under docs/architecture/
  # name a stage only inside a link, inline or by reference.
  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp stages_named(docs, root) do
    pages =
      Path.wildcard(Path.join(docs, "ARCHITECTURE.md")) ++
        Path.wildcard(Path.join(root, "**/*.md"))

    for page <- Enum.sort(pages),
        text =
          page
          |> File.read!()
          # A bracket's text holds no bracket, so each `[` is scanned once.
          |> String.replace(~r/\[[^\[\]]*\]\((?:[^()]|\([^()]*\))*+\)/, "")
          |> String.replace(~r/\[[^\[\]]*\]\[[^\[\]]*\]/, "")
          |> String.replace(~r/^\s{0,3}\[[^\]\n]+\]:\s*\S+.*$/m, "")
          |> String.replace(~r/\[[^\]]*\]/, ""),
        text =~ ~r/\bstages?[ -]\d+/i,
        do: "#{page} names a stage outside a link"
  end

  # Each record's status and where it is, from docs/, and each gap's state, reading ADR.md and each
  # record's file once. D-24 on: its file, its status from the front matter. D-01 to D-23: an anchor
  # in ADR.md, where a record with no status line is accepted and one marked superseded is
  # superseded.
  # Paths under this repository's docs/, or a test's copy, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp records(docs) do
    files =
      for file <- Path.wildcard(Path.join(docs, "adr/[0-9]*.md")),
          [_, number] <- [Regex.run(~r/^(\d{4})-/, Path.basename(file))] do
        status =
          case Regex.run(~r/^status:[ \t]*(\S+)/m, File.read!(file)) do
            [_, status] -> String.downcase(status)
            nil -> "unknown"
          end

        {"D-#{String.to_integer(number)}", status, "adr/" <> Path.basename(file)}
      end

    adr = File.read!(Path.join(docs, "ADR.md"))

    early =
      for [_, number, body] <-
            Regex.scan(~r/<a id="d-(\d{1,9})"><\/a>(.*?)(?=<a id="d-|\n\#{1,6} |\z)/s, adr),
          do: {padded(number), early_status(body), "ADR.md#d-#{number}"}

    all = early ++ files

    %{
      statuses: Map.new(all, fn {record, status, _link} -> {record, status} end),
      links: Map.new(all, fn {record, _status, link} -> {record, link} end),
      gaps: gaps(adr)
    }
  end

  defp padded(number),
    do: "D-#{number |> String.to_integer() |> Integer.to_string() |> String.pad_leading(2, "0")}"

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
  defp gaps(adr) do
    for [_, number, rest] <- Regex.scan(~r/<a id="g-(\d{1,9})"><\/a>([^\n]*)/, adr), into: %{} do
      # A closed gap's id is struck through, as in `~~[G-4](#g-4)~~ | ~~Title.~~ Closed by ...`.
      state =
        if rest =~ ~r/^\s*~~/ or rest =~ ~r/^\s*(?:G-\d+\s*)?\|\s*~~/, do: :closed, else: :open

      {"G-#{number}", state}
    end
  end

  defp anchors_of(docs) do
    roadmap = Path.join(docs, "ROADMAP.md")
    %{roadmap: if(File.exists?(roadmap), do: anchors(roadmap), else: MapSet.new())}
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

      match = Regex.run(~r/\A\#{1,6}[ \t]++(\S.*)\z/, String.trim_trailing(line)) ->
        {fenced, [heading_text(Enum.at(match, 1)) | headings]}

      true ->
        {fenced, headings}
    end
  end

  # A closing run of `#` dropped, trimmed without a regex that could backtrack on a long line.
  defp heading_text(text) do
    case text |> String.trim_trailing("#") |> String.trim_trailing() do
      "" -> text
      trimmed -> trimmed
    end
  end

  defp closes?(fence, opened),
    do: String.first(fence) == String.first(opened) and byte_size(fence) >= byte_size(opened)

  @doc "GitHub's anchor for a heading's text."
  @spec slug(String.t()) :: String.t()
  def slug(heading) do
    heading
    |> String.replace(~r/\[([^\[\]]*)\]\((?:[^()]|\([^()]*\))*+\)/, "\\1")
    |> String.downcase()
    |> String.replace(~r/[^\p{L}\p{N}\s_-]/u, "")
    |> String.replace(" ", "-")
  end
end
