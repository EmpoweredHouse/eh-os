defmodule EhosWeb.ConsoleMapTest do
  # docs/console-map.md says where each page, action and section of the console goes in the
  # console organised around its objects (D-223). This holds it to the router and to the code: a
  # `live` route, an event or a section with no row fails here, and so does a row for a route, an
  # event or a section that is gone, or a section row whose id is not on its page.
  use ExUnit.Case, async: true

  @page "docs/console-map.md"
  @code "lib/ehos_web/**/*.{ex,heex}"
  # What every page of the console can draw: the layout, its components and the banner of the
  # Enterprise warning (D-247), which the layout draws.
  @shared ~w(lib/ehos_web/components/core_components.ex lib/ehos_web/components/layouts.ex
             lib/ehos_web/enterprise_warning.ex)

  # A page: its route, its LiveView or controller, its place.
  @page_row ~r/\A\|\s*`(\/[^`\s]*)`\s*\|\s*`([A-Z][\w.]*)`\s*\|\s*(.+?)\s*\|\s*\z/
  # An action: its event, its module, what it does, its place.
  @action_row ~r/\A\|\s*`([\w:.-]+)`\s*\|\s*`([A-Z][\w.]*)`\s*\|\s*(.+?)\s*\|\s*(.+?)\s*\|\s*\z/
  # A section: its id, its page's route, its place, its states.
  @section_row ~r/\A\|\s*`([\w-]+)`\s*\|\s*`(\/[^`\s]*)`\s*\|\s*(.+?)\s*\|\s*(.+?)\s*\|\s*\z/

  @doc_block ~r/@(?:module)?doc\s+(?:~[sS])?"""\n.*?\n\s*"""/s
  # A section's tag, up to its id. The match stays inside the tag, so a tag with no id cannot take
  # the id of the next one: it crosses no `<` that opens a tag, only `<-` and a comparison.
  @section_start ~r/<(?:\.section|\.table_card|section)\b/
  @section_tag ~r/\G<(\.section|\.table_card|section)\b((?:[^<]|<[-=]|\s<\s)*?)(?<![\w-])id=(?:"([^"]*)"|(\{[^}]*\}))/
  # An event a template binds, one `JS.push/1` sends, or one a colocated hook pushes.
  @sent ~r/phx-(?:click|submit|change)="([^"]+)"|JS\.push\("([^"]+)"|pushEvent\("([^"]+)"/
  @handler ~r/def handle_event\((.*?)\b(?:do\b|do:)/s
  @literal_id ~r/(?<![\w-])id="([^"]+)"/
  @gap ~r/\bgaps?\b/i

  setup_all do
    sources =
      for path <- Path.wildcard(@code),
          into: %{},
          do: {path, path |> File.read!() |> String.replace(@doc_block, "")}

    %{sources: Map.drop(sources, unrouted_live_views(sources))}
  end

  describe "the pages" do
    test "every line of the table's body reads as a row" do
      assert unread("## Pages", @page_row) == []
    end

    # A controller's page, such as the sign-in of an application, has its row by hand: the router
    # does not say which of a controller's GET routes draw a page.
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

    test "every row names a page the router serves, with its module" do
      stale =
        for [_, path, module, _] <- rows("## Pages", @page_row),
            page_module(path) != module,
            do: {path, module}

      assert stale == [],
             "rows in #{@page} whose route the router does not serve with that module: " <>
               inspect(stale)
    end
  end

  describe "the actions" do
    test "every line of the table's body reads as a row" do
      assert unread("## Actions", @action_row) == []
    end

    test "every event the code sends has a row, under the module that sends it", %{
      sources: sources
    } do
      named = for [_, event, module, _, _] <- rows("## Actions", @action_row), do: {module, event}

      assert named -- Enum.uniq(named) == [], "events with more than one row in #{@page}"

      missing = sources |> sent_events() |> MapSet.difference(MapSet.new(named)) |> Enum.sort()

      assert missing == [], "events the code sends with no row in #{@page}: #{inspect(missing)}"
    end

    test "every event a LiveView handles has a row, as an event passed to a component does", %{
      sources: sources
    } do
      named = for [_, event, module, _, _] <- rows("## Actions", @action_row), do: {module, event}

      missing =
        for {module, event} <- handled_events(sources),
            drawn_by = MapSet.new(drawing_modules(module, sources)),
            not Enum.any?(named, fn {row_module, row_event} ->
              row_event == event and MapSet.member?(drawn_by, row_module)
            end),
            do: {module, event}

      assert missing == [], "events handled with no row in #{@page}: #{inspect(missing)}"
    end

    test "every row is an event the code sends or handles", %{sources: sources} do
      known = MapSet.union(sent_events(sources), handled_events(sources))

      stale =
        for [_, event, module, _, _] <- rows("## Actions", @action_row),
            not MapSet.member?(known, {module, event}),
            do: {module, event}

      assert stale == [], "rows in #{@page} for events the code does not have: #{inspect(stale)}"
    end
  end

  describe "the sections" do
    test "every line of the table's body reads as a row" do
      assert unread("## Sections", @section_row) == []
    end

    test "every section the code draws has a row", %{sources: sources} do
      named =
        for [_, id, _, _, _] <- rows("## Sections", @section_row), into: MapSet.new(), do: id

      missing = sources |> code_sections() |> MapSet.difference(named) |> Enum.sort()

      assert missing == [], "sections of the code with no row in #{@page}: #{inspect(missing)}"
    end

    test "every row names an id that the code of its page draws", %{sources: sources} do
      pairs = for [_, id, path, _, _] <- rows("## Sections", @section_row), do: {id, path}

      assert pairs -- Enum.uniq(pairs) == [], "sections with more than one row on one page"

      unknown_routes = for {id, path} <- pairs, is_nil(page_module(path)), do: {id, path}

      assert unknown_routes == [],
             "rows in #{@page} on routes the router does not have: #{inspect(unknown_routes)}"

      elsewhere =
        for {id, path} <- pairs,
            module = page_module(path),
            not is_nil(module),
            not MapSet.member?(page_ids(module, sources), id),
            do: {id, path}

      assert elsewhere == [],
             "rows in #{@page} whose id the code of their page does not draw: " <>
               inspect(elsewhere)
    end

    test "the code's sections each name their id, or take it from callers that do", %{
      sources: sources
    } do
      unread =
        for {path, source} <- sources,
            section <- scan_sections(source),
            reason = unreadable(section, source, sources),
            reason != nil,
            do: {path, reason}

      assert unread == [],
             "sections whose id the map cannot read (name it as a string, or take it as @id " <>
               "from callers that name it): " <> inspect(unread)
    end
  end

  test "no row is left without its place" do
    places =
      Enum.map(rows("## Pages", @page_row), &Enum.at(&1, 3)) ++
        Enum.map(rows("## Actions", @action_row), &Enum.at(&1, 4)) ++
        Enum.map(rows("## Sections", @section_row), &Enum.at(&1, 3))

    assert Enum.filter(places, &Regex.match?(@gap, &1)) == [], "rows of #{@page} that say gap"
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

  # The module that serves a GET route: its LiveView, or its controller.
  defp page_module(path) do
    Enum.find_value(Phoenix.Router.routes(EhosWeb.Router), &serving_module(&1, path))
  end

  defp serving_module(%{verb: :get, path: path, metadata: metadata, plug: plug}, path) do
    case metadata do
      %{phoenix_live_view: {module, _action, _opts, _extra}} -> inspect(module)
      _controller -> inspect(plug)
    end
  end

  defp serving_module(_route, _path), do: nil

  # A LiveView of the code that this build's router does not route, such as the graph for
  # developers, which only development has.
  defp unrouted_live_views(sources) do
    routed = for {_path, module} <- live_routes(), into: MapSet.new(), do: module

    for {path, source} <- sources,
        String.contains?(source, "use EhosWeb, :live_view"),
        not MapSet.member?(routed, module_of(source)),
        do: path
  end

  # The ids of the files that draw a page: its module's, those of the modules it names, a
  # controller's templates, and the shell around every page.
  defp page_ids(module, sources) do
    for file <- page_files(module, sources),
        [_, id] <- Regex.scan(@literal_id, Map.get(sources, file, "")),
        into: MapSet.new(),
        do: id
  end

  defp page_files(module, sources) do
    own = Enum.uniq([module, String.replace_suffix(module, "Controller", "HTML")])
    named = Enum.flat_map(own, &named_modules(&1, sources))
    Enum.uniq(Enum.flat_map(own ++ named, &module_files(&1, sources)) ++ @shared)
  end

  # The modules whose code draws a page, so whose events the page handles: those of its files.
  defp drawing_modules(module, sources) do
    for file <- page_files(module, sources),
        [_, name] <- Regex.scan(~r/defmodule\s+([\w.]+)/, Map.get(sources, file, "")),
        uniq: true,
        do: name
  end

  # The modules a page's code names, but not another routed LiveView: a page that links to
  # another does not draw its sections.
  defp named_modules(module, sources) do
    routed =
      for {_path, live_view} <- live_routes(),
          live_view != module,
          into: MapSet.new(),
          do: live_view

    for file <- module_files(module, sources),
        [name] <- Regex.scan(~r/EhosWeb(?:\.[A-Z]\w*)+/, Map.get(sources, file, "")),
        not MapSet.member?(routed, name),
        uniq: true,
        do: name
  end

  # A module's file, and the files of the directory beside it (`application_live/`,
  # `page_html/`).
  defp module_files(module, sources) do
    case Enum.find(sources, fn {_path, source} -> module_of(source) == module end) do
      {path, _source} ->
        directory = Path.rootname(path) <> "/"
        [path | for(other <- Map.keys(sources), String.starts_with?(other, directory), do: other)]

      nil ->
        []
    end
  end

  defp scan_sections(source) do
    for {at, _length} <- @section_start |> Regex.scan(source, return: :index) |> List.flatten() do
      case Regex.run(@section_tag, source, offset: at, return: :index) do
        nil ->
          {at, if(binary_part(source, at, 8) == "<section", do: :none, else: :unread)}

        [_, tag, attributes | id] ->
          {at,
           id_of(
             capture(source, tag),
             capture(source, attributes),
             Enum.map(id, &capture(source, &1))
           )}
      end
    end
  end

  defp id_of(_tag, _attributes, [literal]) when literal != "", do: {:literal, literal}
  defp id_of(_tag, _attributes, [""]), do: {:expression, ~s(id="")}
  defp id_of(_tag, _attributes, [_literal, "{@id}"]), do: :from_callers

  # A `<section>` that `:for` repeats is an item of a list, which has the row as a whole.
  defp id_of("section", attributes, [_literal, expression]) do
    if String.contains?(attributes, ":for="), do: :item, else: {:expression, expression}
  end

  defp id_of(_tag, _attributes, [_literal, expression]), do: {:expression, expression}

  defp capture(_source, {-1, 0}), do: ""
  defp capture(source, {at, length}), do: binary_part(source, at, length)

  # A plain `<section>` with no id is a page's frame, not one of its sections. `<.section>` and
  # `<.table_card>` require an id, so one whose id the scan does not reach is a failure.
  defp unreadable({_at, {:literal, _id}}, _source, _sources), do: nil
  defp unreadable({_at, :none}, _source, _sources), do: nil
  defp unreadable({_at, :item}, _source, _sources), do: nil

  defp unreadable({at, :unread}, source, _sources),
    do: "a tag whose id the map cannot reach: " <> binary_part(source, at, 40)

  defp unreadable({_at, {:expression, expression}}, _source, _sources), do: expression

  defp unreadable({at, :from_callers}, source, sources) do
    case component_ids(at, source, sources) do
      {:ok, []} -> "a component whose callers name no id"
      {:ok, _ids} -> nil
      {:error, reason} -> reason
    end
  end

  defp code_sections(sources) do
    for {_path, source} <- sources,
        {at, id} <- scan_sections(source),
        section_id <- section_ids(id, at, source, sources),
        into: MapSet.new(),
        do: section_id
  end

  defp section_ids({:literal, id}, _at, _source, _sources), do: [id]

  defp section_ids(:from_callers, at, source, sources) do
    case component_ids(at, source, sources) do
      {:ok, ids} -> ids
      {:error, _reason} -> []
    end
  end

  defp section_ids(_unread, _at, _source, _sources), do: []

  # A section whose id is `{@id}` is a component's: its ids are the ids its callers give, called
  # as `<.name` or `<Module.name`.
  defp component_ids(at, source, sources) do
    case Regex.scan(~r/defp?\s+(\w+)\(/, binary_part(source, 0, at)) do
      [] ->
        {:error, "a section that takes @id outside a function component"}

      heads ->
        [_, component] = List.last(heads)
        caller = ~r/<(?:[A-Z][\w.]*)?\.#{component}\b[^<]*?(?<![\w-])id="([^"]+)"/

        {:ok, for({_path, other} <- sources, [_, id] <- Regex.scan(caller, other), do: id)}
    end
  end

  defp sent_events(sources) do
    for {_path, source} <- sources,
        [_ | events] <- Regex.scan(@sent, source),
        event <- events,
        event != "",
        into: MapSet.new(),
        do: {module_of(source), event}
  end

  # The events of each `handle_event/3` clause: a string as its first argument, or the strings
  # its guard lists (`when action in ["agree", "withdraw"]`).
  defp handled_events(sources) do
    for {_path, source} <- sources,
        [_, head] <- Regex.scan(@handler, source),
        event <- head_events(head),
        into: MapSet.new(),
        do: {module_of(source), event}
  end

  defp head_events(head) do
    case Regex.run(~r/\A\s*"([^"]+)"/, head) do
      [_, event] ->
        [event]

      nil ->
        for [_, list] <- Regex.scan(~r/when\s+\w+\s+in\s+\[([^\]]*)\]/, head),
            [_, event] <- Regex.scan(~r/"([^"]+)"/, list),
            do: event
    end
  end

  defp module_of(source) do
    case Regex.run(~r/defmodule\s+([\w.]+)/, source) do
      [_, module] -> module
      nil -> nil
    end
  end
end
