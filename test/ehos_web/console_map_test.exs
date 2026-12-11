defmodule EhosWeb.ConsoleMapTest do
  # docs/console-map.md says where each page, action and section of the console goes in the
  # console organised around its objects (D-223). This holds it to the router and to the code: a
  # `live` route, an event or a section with no row fails here, and so does a row for a route, an
  # event or a section that is gone.
  use ExUnit.Case, async: true

  @page "docs/console-map.md"
  @code "lib/ehos_web/**/*.{ex,heex}"

  # A page: its route, its LiveView or controller, its place.
  @page_row ~r/\A\|\s*`(\/[^`\s]*)`\s*\|\s*`([A-Z][\w.]*)`\s*\|\s*(.+?)\s*\|\s*\z/
  # An action: its event, its module, what it does, its place.
  @action_row ~r/\A\|\s*`([\w:.-]+)`\s*\|\s*`([A-Z][\w.]*)`\s*\|\s*(.+?)\s*\|\s*(.+?)\s*\|\s*\z/
  # A section: its id, its page's route, its place, its states.
  @section_row ~r/\A\|\s*`([\w-]+)`\s*\|\s*`(\/[^`\s]*)`\s*\|\s*(.+?)\s*\|\s*(.+?)\s*\|\s*\z/

  @doc_block ~r/@(?:module)?doc\s+(?:~[sS])?"""\n.*?\n\s*"""/s
  @section_tag ~r/<\.(?:section|table_card)\b.*?(?<![\w-])id=(?:"([^"]*)"|(\{[^}]*\}))/s
  @event ~r/phx-(?:click|submit|change)="([^"]+)"|JS\.push\("([^"]+)"/
  @literal_id ~r/(?<![\w-])id="([^"]+)"/
  @gap ~r/\bgaps?\b/i

  describe "the pages" do
    test "every line of the table's body reads as a row" do
      assert unread("## Pages", @page_row) == []
    end

    test "every live route of the router has one row, naming its LiveView" do
      named = for [_, path, module, _place] <- rows("## Pages", @page_row), do: {path, module}
      paths = Enum.map(named, &elem(&1, 0))

      assert paths -- Enum.uniq(paths) == [], "routes with more than one row in #{@page}"

      missing =
        for {path, module} <- live_routes(),
            not Enum.member?(named, {path, module}),
            do: {path, module}

      assert missing == [],
             "live routes with no row in #{@page}, or a row naming another LiveView: " <>
               inspect(missing)
    end

    test "every row names a route of the router" do
      routes =
        for route <- Phoenix.Router.routes(EhosWeb.Router), route.verb == :get, do: route.path

      stale = for [_, path, _, _] <- rows("## Pages", @page_row), path not in routes, do: path

      assert stale == [],
             "rows in #{@page} for routes the router does not have: #{inspect(stale)}"
    end
  end

  describe "the actions" do
    test "every line of the table's body reads as a row" do
      assert unread("## Actions", @action_row) == []
    end

    test "every event the console's code sends has one row, and every row is such an event" do
      named = for [_, event, module, _, _] <- rows("## Actions", @action_row), do: {module, event}
      events = code_events()

      assert named -- Enum.uniq(named) == [], "events with more than one row in #{@page}"

      missing = events |> MapSet.difference(MapSet.new(named)) |> Enum.sort()
      stale = named |> MapSet.new() |> MapSet.difference(events) |> Enum.sort()

      assert missing == [], "events of the code with no row in #{@page}: #{inspect(missing)}"
      assert stale == [], "rows in #{@page} for events the code does not send: #{inspect(stale)}"
    end
  end

  describe "the sections" do
    test "every line of the table's body reads as a row" do
      assert unread("## Sections", @section_row) == []
    end

    test "every section the code draws has a row" do
      named =
        for [_, id, _, _, _] <- rows("## Sections", @section_row), into: MapSet.new(), do: id

      missing = code_sections() |> MapSet.difference(named) |> Enum.sort()

      assert missing == [], "sections of the code with no row in #{@page}: #{inspect(missing)}"
    end

    test "every row names an id of the code and a route of the router" do
      ids = MapSet.union(code_sections(), literal_ids())

      routes =
        for route <- Phoenix.Router.routes(EhosWeb.Router), route.verb == :get, do: route.path

      rows = rows("## Sections", @section_row)

      unknown_ids = for [_, id, _, _, _] <- rows, not MapSet.member?(ids, id), do: id
      unknown_routes = for [_, id, path, _, _] <- rows, path not in routes, do: {id, path}
      pairs = for [_, id, path, _, _] <- rows, do: {id, path}

      assert unknown_ids == [],
             "rows in #{@page} for ids the code does not have: #{inspect(unknown_ids)}"

      assert unknown_routes == [],
             "rows in #{@page} on routes the router does not have: #{inspect(unknown_routes)}"

      assert pairs -- Enum.uniq(pairs) == [], "sections with more than one row on one page"
    end
  end

  test "no row is left without its place" do
    places =
      Enum.map(rows("## Pages", @page_row), &Enum.at(&1, 3)) ++
        Enum.map(rows("## Actions", @action_row), &Enum.at(&1, 4)) ++
        Enum.map(rows("## Sections", @section_row), &Enum.at(&1, 3))

    assert Enum.filter(places, &Regex.match?(@gap, &1)) == [], "rows of #{@page} that say gap"
  end

  test "the code's sections each name their id plainly, or take it from their callers" do
    unread =
      for {path, source} <- sources(),
          {_at, literal, expression} <- scan_sections(source),
          literal == "" and expression != "{@id}",
          do: {path, expression}

    assert unread == [],
           "sections whose id the map cannot read (name it as a string, or take it as @id): " <>
             inspect(unread)
  end

  defp table_lines(heading) do
    [_before, section] = @page |> File.read!() |> String.split(heading <> "\n", parts: 2)
    section |> String.split("\n") |> Enum.take_while(&(not String.starts_with?(&1, "## ")))
  end

  defp rows(heading, pattern) do
    for line <- table_lines(heading), row = Regex.run(pattern, line), row != nil, do: row
  end

  defp unread(heading, pattern) do
    [_head, _rule | body] = Enum.filter(table_lines(heading), &String.starts_with?(&1, "|"))
    Enum.reject(body, &Regex.match?(pattern, &1))
  end

  defp live_routes do
    for %{metadata: %{phoenix_live_view: {module, _action, _opts, _extra}}} = route <-
          Phoenix.Router.routes(EhosWeb.Router),
        uniq: true,
        do: {route.path, inspect(module)}
  end

  defp sources do
    for path <- Path.wildcard(@code),
        do: {path, path |> File.read!() |> String.replace(@doc_block, "")}
  end

  defp scan_sections(source) do
    for match <- Regex.scan(@section_tag, source, return: :index) do
      [{at, _length}, literal, expression] = match ++ List.duplicate({-1, 0}, 3 - length(match))
      {at, capture(source, literal), capture(source, expression)}
    end
  end

  defp capture(_source, {-1, 0}), do: ""
  defp capture(source, {at, length}), do: binary_part(source, at, length)

  # A section whose id is `{@id}` is a component's: its ids are the ids its callers pass.
  defp code_sections do
    sources = sources()

    for {_path, source} <- sources,
        {at, literal, _expression} <- scan_sections(source),
        id <- section_ids(literal, at, source, sources),
        into: MapSet.new(),
        do: id
  end

  defp section_ids("", at, source, sources) do
    component = enclosing_function(binary_part(source, 0, at))
    caller = ~r/<\.#{component}\b.*?(?<![\w-])id="([^"]+)"/s
    for {_path, other} <- sources, [_, id] <- Regex.scan(caller, other), do: id
  end

  defp section_ids(literal, _at, _source, _sources), do: [literal]

  defp enclosing_function(before) do
    ~r/def\s+(\w+)\(assigns\)/ |> Regex.scan(before) |> List.last() |> List.last()
  end

  defp code_events do
    for {path, source} <- sources(),
        [_ | events] <- Regex.scan(@event, source),
        event <- events,
        event != "",
        into: MapSet.new(),
        do: {module_of(path, source), event}
  end

  defp module_of(path, source) do
    case Regex.run(~r/defmodule\s+([\w.]+)/, source) do
      [_, module] -> module
      nil -> path
    end
  end

  defp literal_ids do
    for {_path, source} <- sources(),
        [_, id] <- Regex.scan(@literal_id, source),
        into: MapSet.new(),
        do: id
  end
end
