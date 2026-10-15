defmodule Ehos.Dev.Diagrams do
  @moduledoc """
  The architecture's diagrams (D-107): hand-laid SVG sources in `docs/architecture/diagrams/`,
  written into `docs/architecture/img/` in `ehos_design`'s colours and fonts, light and dark.

  A source is data, never code. It is refused before it is parsed when it is not UTF-8, carries a
  DTD or holds a processing instruction, so it cannot pull a file from the machine that generates
  it. After parsing it is held to a list of elements, attributes, classes and local references, to
  the connector rules and to the budget. Its header names its title, its description, the glossary
  words its parts' names use, and the names that are technical rather than words of the glossary:

      <!-- title: EHOS runs beside the client's applications -->
      <!-- desc: One sentence about what the diagram shows. -->
      <!-- words: application, governance plane, operator -->
      <!-- technical: Kubernetes, eh_os_contract -->
      <svg viewBox="0 0 1000 680" xmlns="http://www.w3.org/2000/svg"> … </svg>

  The output is written here, with every value escaped, never copied from the source as text.
  """

  require Record

  Record.defrecordp(
    :element,
    :xmlElement,
    Record.extract(:xmlElement, from_lib: "xmerl/include/xmerl.hrl")
  )

  Record.defrecordp(
    :attribute,
    :xmlAttribute,
    Record.extract(:xmlAttribute, from_lib: "xmerl/include/xmerl.hrl")
  )

  Record.defrecordp(
    :text,
    :xmlText,
    Record.extract(:xmlText, from_lib: "xmerl/include/xmerl.hrl")
  )

  @sources "docs/architecture/diagrams"
  @outputs "docs/architecture/img"
  @glossary "docs/ARCHITECTURE.md"
  @licences ~w(OFL-albert-sans.txt OFL-jetbrains-mono.txt)

  @elements ~w(svg g defs marker path line polyline polygon rect circle ellipse text tspan use)
  @attributes ~w(class id x y x1 y1 x2 y2 cx cy r rx ry width height d points transform viewBox
                 text-anchor marker-start marker-mid marker-end markerWidth markerHeight refX refY
                 orient href xlink:href xmlns xmlns:xlink)
  @references ~w(href xlink:href)
  @marker_references ~w(marker-start marker-mid marker-end)

  # The skin: each class, the tokens it takes, and the face its text is set in. A class not here is
  # refused, so a part's look comes from its class alone.
  @skin %{
    "bg" => {"fill: var(--canvas)", nil},
    "mask" => {"fill: var(--canvas)", nil},
    "knock" => {"fill: var(--canvas)", nil},
    "zone" => {"fill: var(--surface-1); stroke: var(--border-soft); stroke-width: 0.8", nil},
    "zlabel" => {"fill: var(--text-tertiary); letter-spacing: 0.08em", {:mono, 500, 8}},
    "n-focal" => {"fill: var(--accent-soft); stroke: var(--accent-ink); stroke-width: 1.2", nil},
    "n-back" => {"fill: var(--surface-3); stroke: var(--text-primary); stroke-width: 1", nil},
    "n-store" =>
      {"fill: var(--border-faint); stroke: var(--text-secondary); stroke-width: 1", nil},
    "n-shared" => {"fill: var(--surface-1); stroke: var(--text-tertiary); stroke-width: 1", nil},
    "n-ext" => {"fill: var(--border-faint); stroke: var(--border-strong); stroke-width: 1", nil},
    "chip" => {"fill: var(--surface-3); stroke: var(--border-soft); stroke-width: 1", nil},
    "tag" => {"fill: none; stroke: var(--border-strong); stroke-width: 0.8", nil},
    "tag-focal" => {"fill: none; stroke: var(--accent-ink); stroke-width: 0.8", nil},
    "tagt" => {"fill: var(--text-tertiary); letter-spacing: 0.08em", {:mono, 500, 7}},
    "tagt-focal" => {"fill: var(--accent-ink); letter-spacing: 0.08em", {:mono, 500, 7}},
    "name" => {"fill: var(--text-primary); letter-spacing: -0.01em", {:sans, 500, 13}},
    "chipt" => {"fill: var(--text-primary)", {:sans, 400, 11}},
    "sub" => {"fill: var(--text-secondary)", {:mono, 400, 9.5}},
    "arr" => {"fill: none; stroke: var(--text-secondary); stroke-width: 1.2", nil},
    "uses" =>
      {"fill: none; stroke: var(--text-tertiary); stroke-width: 1; stroke-dasharray: 4 3", nil},
    "ring" => {"fill: none; stroke: var(--text-secondary); stroke-width: 1.2", nil},
    "head" => {"fill: var(--text-secondary)", nil},
    "lbl" => {"fill: var(--text-secondary); letter-spacing: 0.06em", {:mono, 500, 8.5}},
    "badge" => {"fill: var(--text-primary)", nil},
    "badget" => {"fill: var(--canvas)", {:mono, 500, 8}},
    "rule" => {"stroke: var(--border-soft); stroke-width: 0.8", nil},
    "keyt" => {"fill: var(--text-primary)", {:sans, 400, 11.5}},
    "legt" => {"fill: var(--text-secondary)", {:sans, 400, 10}},
    "eyes" => {"fill: var(--text-tertiary); letter-spacing: 0.08em", {:mono, 500, 8}},
    "legend" => {"", nil},
    "key" => {"", nil},
    # Maturity (D-106) is a part's outline, never a connector's: a connector's dashes mean optional
    # or asynchronous.
    "m-building" => {"", nil},
    "m-decided" => {"", nil},
    "m-planned" => {"stroke-dasharray: 5 4", nil},
    "m-idea" => {"stroke-dasharray: 2 4", nil},
    "m-open" => {"stroke: var(--text-muted)", nil}
  }

  @parts ~w(n-focal n-back n-store n-shared n-ext)
  @connectors ~w(arr uses ring)
  @max_parts 9
  @max_connectors 12

  @faces %{
    {:sans, 400} => {"Albert Sans", "albert-sans-latin-400-normal.woff2"},
    {:sans, 500} => {"Albert Sans", "albert-sans-latin-500-normal.woff2"},
    {:mono, 400} => {"JetBrains Mono", "jetbrains-mono-latin-400-normal.woff2"},
    {:mono, 500} => {"JetBrains Mono", "jetbrains-mono-latin-500-normal.woff2"}
  }

  @tokens ~w(canvas surface-1 surface-3 text-primary text-secondary text-tertiary text-muted
             border-faint border-soft border-strong accent-ink accent-soft sans mono)

  @typedoc "What the skin is made of: the tokens of each theme, the fonts and their licences."
  @type design :: %{light: map(), dark: map(), fonts: Path.t()}

  @doc "Where the sources are."
  @spec sources() :: Path.t()
  def sources, do: @sources

  @doc "Where the outputs are written."
  @spec outputs() :: Path.t()
  def outputs, do: @outputs

  @doc "The licence files copied beside the outputs."
  @spec licences() :: [String.t()]
  def licences, do: @licences

  @doc """
  The skin from `ehos_design`: its light and dark tokens from `colors_and_type.css`, and the
  directory of its fonts and their licences (D-72).
  """
  @spec design() :: design()
  # The files read are ehos_design's own, in its priv directory, never a path from a request.
  # sobelow_skip ["Traversal.FileModule"]
  def design do
    priv = :ehos_design |> :code.priv_dir() |> to_string()
    css = File.read!(Path.join(priv, "css/colors_and_type.css"))

    %{
      light: tokens(css, :light),
      dark: tokens(css, :dark),
      fonts: Path.join(priv, "static/ehos_design/fonts")
    }
  end

  @doc """
  The tokens of one theme in `colors_and_type.css`, each `var(…)` resolved. Dark is the
  stylesheet's `:root`; light is that with its `prefers-color-scheme: light` block over it.
  """
  @spec tokens(String.t(), :light | :dark) :: %{String.t() => String.t()}
  def tokens(css, theme) do
    css = String.replace(css, ~r{/\*.*?\*/}s, "")
    [_, root] = Regex.run(~r/(?<!\S):root\s*\{([^}]*)\}/, css)
    dark = declarations(root)

    vars =
      case theme do
        :dark ->
          dark

        :light ->
          [_, light] =
            Regex.run(
              ~r/@media\s*\(prefers-color-scheme:\s*light\)\s*\{\s*:root\s*\{([^}]*)\}/,
              css
            )

          Map.merge(dark, declarations(light))
      end

    Map.new(@tokens, fn name -> {name, resolve(vars, name)} end)
  end

  defp declarations(block) do
    ~r/--([\w-]+)\s*:\s*([^;]+);/
    |> Regex.scan(block, capture: :all_but_first)
    |> Map.new(fn [name, value] -> {name, String.trim(value)} end)
  end

  defp resolve(vars, name) do
    value = Map.fetch!(vars, name)

    Regex.replace(~r/var\(--([\w-]+)\)/, value, fn _, other -> resolve(vars, other) end)
  end

  @doc "The glossary's words, from the table of ARCHITECTURE.md's \"The words it uses\"."
  @spec glossary(Path.t()) :: [String.t()]
  # This repository's top page, or a test's copy, never a path from a request.
  # sobelow_skip ["Traversal.FileModule"]
  def glossary(page \\ @glossary) do
    ~r/^\| \*\*([^*]+)\*\*/m
    |> Regex.scan(File.read!(page), capture: :all_but_first)
    |> Enum.map(fn [word] -> word |> String.replace("`", "") |> String.downcase() end)
  end

  @doc """
  The output for a source: `{:ok, svg}`, or `{:error, reasons}` naming each thing the source may
  not hold or breaks.
  """
  @spec render(String.t(), String.t(), design(), [String.t()]) ::
          {:ok, String.t()} | {:error, [String.t()]}
  def render(source, id, design, glossary) do
    with :ok <- readable(source),
         {:ok, header, body} <- header(source),
         {:ok, svg} <- parse(body) do
      case problems(svg, id, header, glossary) do
        [] -> {:ok, write(svg, id, header, design)}
        problems -> {:error, problems}
      end
    end
  end

  # Refused before parsing: what a parser would act on rather than read.
  defp readable(source) do
    cond do
      String.starts_with?(source, <<0xEF, 0xBB, 0xBF>>) ->
        {:error, ["a byte-order mark"]}

      # UTF-16 of plain text is valid UTF-8, with a NUL beside every character.
      not String.valid?(source) or String.contains?(source, <<0>>) ->
        {:error, ["text that is not UTF-8"]}

      source =~ ~r/<!DOCTYPE/i ->
        {:error, ["a DOCTYPE"]}

      source =~ ~r/<!ENTITY/i ->
        {:error, ["an ENTITY"]}

      source =~ ~r/<\?(?!xml\s)/ ->
        {:error, ["a processing instruction"]}

      declared_encoding(source) not in [nil, "utf-8"] ->
        {:error, ["an encoding other than UTF-8"]}

      true ->
        :ok
    end
  end

  defp declared_encoding(source) do
    case Regex.run(~r/<\?xml[^>]*encoding=["']([^"']+)["']/, source) do
      [_, encoding] -> String.downcase(encoding)
      nil -> nil
    end
  end

  defp header(source) do
    case String.split(source, ~r/<svg[\s>]/, parts: 2, include_captures: true) do
      [head, open, rest] ->
        fields =
          ~r/<!--\s*([a-z]+):\s*(.*?)\s*-->/s
          |> Regex.scan(head, capture: :all_but_first)
          |> Map.new(fn [key, value] -> {key, value} end)

        missing = for key <- ~w(title desc), Map.get(fields, key, "") == "", do: key

        if missing == [] do
          {:ok,
           %{
             title: fields["title"],
             desc: fields["desc"],
             words: list(fields["words"]),
             technical: list(fields["technical"])
           }, open <> rest}
        else
          {:error, Enum.map(missing, &"no #{&1} in its header")}
        end

      _no_svg ->
        {:error, ["no <svg> element"]}
    end
  end

  defp list(nil), do: []

  defp list(value),
    do: value |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

  defp parse(body) do
    {svg, _rest} = :xmerl_scan.string(:binary.bin_to_list(body), quiet: true, encoding: ~c"utf-8")
    {:ok, svg}
  catch
    :exit, reason -> {:error, ["XML that does not parse: #{inspect(reason, limit: 5)}"]}
  end

  # Everything the source breaks, in the order a reader would fix it.
  defp problems(svg, id, header, glossary) do
    nodes = walk(svg, [])

    Enum.concat([
      shape(nodes),
      identifiers(nodes, id),
      connectors(nodes),
      masks(nodes),
      budget(nodes),
      words(nodes, header, glossary)
    ])
  end

  # Every element in document order, with its parent elements' classes.
  defp walk(element(name: name, attributes: attrs, content: content), ancestors) do
    node = %{
      name: Atom.to_string(name),
      attrs: Enum.map(attrs, &pair/1),
      text: text_of(content),
      inside: ancestors
    }

    classes = classes(node)

    [
      node
      | Enum.flat_map(content, fn
          element() = child -> walk(child, classes ++ ancestors)
          _other -> []
        end)
    ]
  end

  defp pair(attribute(name: name, value: value)), do: {Atom.to_string(name), to_string(value)}

  defp text_of(content) do
    content
    |> Enum.flat_map(fn
      text(value: value) -> [List.to_string(value)]
      element(content: inner) -> [text_of(inner)]
      _other -> []
    end)
    |> Enum.join()
    |> String.trim()
  end

  defp attr(node, name), do: List.keyfind(node.attrs, name, 0, {name, nil}) |> elem(1)
  defp classes(node), do: (attr(node, "class") || "") |> String.split()
  defp number(node, name), do: node |> attr(name) |> to_float()

  defp to_float(nil), do: nil

  defp to_float(value) do
    case Float.parse(value) do
      {float, _rest} -> float
      :error -> nil
    end
  end

  defp shape(nodes) do
    Enum.flat_map(nodes, fn node ->
      elements = if node.name in @elements, do: [], else: ["the element <#{node.name}>"]

      attributes =
        for {name, value} <- node.attrs, problem = attribute_problem(name, value), do: problem

      unknown =
        for class <- classes(node), not Map.has_key?(@skin, class), do: "the class #{class}"

      elements ++ attributes ++ unknown
    end)
    |> Enum.uniq()
  end

  defp attribute_problem(name, value) do
    cond do
      name not in @attributes ->
        "the attribute #{name}"

      name in @references and not (value =~ ~r/^#[A-Za-z][\w-]*$/) ->
        "the reference #{value}"

      name in @marker_references and not (value =~ ~r/^url\(#[A-Za-z][\w-]*\)$/) ->
        "the reference #{value}"

      true ->
        nil
    end
  end

  # An id is prefixed with the diagram's, so two diagrams inlined in one page cannot share one.
  defp identifiers(nodes, id) do
    for node <- nodes,
        value = attr(node, "id"),
        not String.starts_with?(value, id <> "-"),
        do: "the id #{value}, which does not start with #{id}-"
  end

  defp connectors(nodes) do
    for node <- nodes,
        Enum.any?(classes(node), &(&1 in ~w(arr uses))),
        not orthogonal?(node),
        do: "a connector that is not orthogonal: #{describe(node)}"
  end

  defp orthogonal?(%{name: "line"} = node),
    do: number(node, "x1") == number(node, "x2") or number(node, "y1") == number(node, "y2")

  # Only moves, horizontal and vertical runs, and the quadratic corners that round them.
  defp orthogonal?(%{name: "path"} = node), do: attr(node, "d") =~ ~r/^[MmHhVvQq0-9.,\s-]+$/
  defp orthogonal?(_node), do: true

  # Every connector label sits on a mask drawn before it, and no part is drawn over a mask.
  defp masks(nodes) do
    indexed = Enum.with_index(nodes)
    masks = for {node, i} <- indexed, "mask" in classes(node), do: {box(node), i}

    unmasked =
      for {node, i} <- indexed,
          "lbl" in classes(node),
          not Enum.any?(masks, fn {box, j} -> j < i and inside?(box, node) end),
          do: "a label with no mask under it: #{node.text}"

    covered =
      for {node, i} <- indexed,
          part?(node),
          {box, j} <- masks,
          j < i and overlap?(box, box(node)),
          do: "a part drawn over a label's mask: #{describe(node)}"

    unmasked ++ Enum.uniq(covered)
  end

  defp box(node),
    do:
      {number(node, "x") || 0.0, number(node, "y") || 0.0, number(node, "width") || 0.0,
       number(node, "height") || 0.0}

  defp inside?({x, y, w, h}, node) do
    {tx, ty} = {number(node, "x"), number(node, "y")}
    tx >= x and tx <= x + w and ty >= y and ty <= y + h
  end

  defp overlap?({x1, y1, w1, h1}, {x2, y2, w2, h2}),
    do: x1 < x2 + w2 and x2 < x1 + w1 and y1 < y2 + h2 and y2 < y1 + h1

  defp part?(node), do: node.name == "rect" and Enum.any?(classes(node), &(&1 in @parts))
  defp in_legend?(node), do: Enum.any?(node.inside, &(&1 in ~w(legend key)))

  defp budget(nodes) do
    drawn = Enum.reject(nodes, &in_legend?/1)
    parts = Enum.count(drawn, &part?/1)
    connectors = Enum.count(drawn, fn node -> Enum.any?(classes(node), &(&1 in @connectors)) end)

    Enum.concat([
      if(parts > @max_parts, do: ["#{parts} parts, more than #{@max_parts}"], else: []),
      if(connectors > @max_connectors,
        do: ["#{connectors} connectors, more than #{@max_connectors}"],
        else: []
      )
    ])
  end

  # A part's name is a glossary word or a technical name, and no text says "binding" alone, which
  # the glossary forbids: a person reads "role binding" or "resource binding".
  defp words(nodes, header, glossary) do
    unknown = for word <- header.words, String.downcase(word) not in glossary, do: word

    names =
      for node <- nodes,
          "name" in classes(node),
          node.text not in header.technical,
          not Enum.any?(
            header.words,
            &String.contains?(String.downcase(node.text), String.downcase(&1))
          ),
          do: "the name #{node.text}, which is neither a word of its header nor technical"

    alone =
      for node <- nodes,
          node.text =~ ~r/(?<!role |resource )\bbindings?\b/i,
          do: "\"binding\" alone in: #{node.text}"

    Enum.map(unknown, &"the word #{&1}, which is not in the glossary") ++
      names ++ Enum.uniq(alone)
  end

  defp describe(node),
    do: "<#{node.name} #{Enum.map_join(node.attrs, " ", fn {k, v} -> "#{k}=\"#{v}\"" end)}>"

  ## Writing

  defp write(element(attributes: attrs, content: content), id, header, design) do
    view_box = attrs |> Enum.map(&pair/1) |> List.keyfind("viewBox", 0) |> elem(1)
    [_, _, width, height] = String.split(view_box)
    used = used_classes(content)

    root = [
      {"xmlns", "http://www.w3.org/2000/svg"},
      {"id", id},
      {"viewBox", view_box},
      {"width", width},
      {"height", height},
      {"role", "img"},
      {"aria-labelledby", "#{id}-title #{id}-desc"}
    ]

    IO.iodata_to_binary([
      ~s(<?xml version="1.0" encoding="UTF-8"?>\n),
      "<!-- Generated by `mix ehos.gen.diagrams` from #{@sources}/#{id}.svg (D-107). Do not edit. ",
      "The fonts are Albert Sans and JetBrains Mono, under the SIL Open Font License 1.1: ",
      "see OFL-albert-sans.txt and OFL-jetbrains-mono.txt beside this file. -->\n",
      "<svg",
      attributes(root),
      ">\n",
      ~s(  <title id="#{id}-title">#{escape(header.title)}</title>\n),
      ~s(  <desc id="#{id}-desc">#{escape(header.desc)}</desc>\n),
      "  <defs><style>",
      escape(stylesheet(id, used, design)),
      "</style></defs>\n",
      Enum.map(content, &serialize(&1, 1)),
      "</svg>\n"
    ])
  end

  defp used_classes(content) do
    content
    |> Enum.flat_map(fn
      element() = child -> walk(child, [])
      _other -> []
    end)
    |> Enum.flat_map(&classes/1)
    |> MapSet.new()
  end

  defp stylesheet(id, used, design) do
    scope = "#" <> id
    classes = used |> Enum.sort() |> Enum.filter(&Map.has_key?(@skin, &1))

    faces =
      classes
      |> Enum.flat_map(fn class ->
        case @skin[class] do
          {_rule, {family, weight, _size}} -> [{family, weight}]
          _no_text -> []
        end
      end)
      |> Enum.uniq()
      |> Enum.sort()

    [
      "#{scope}{#{variables(design.light)}}",
      "@media (prefers-color-scheme: dark){#{scope}{#{variables(design.dark)}}}",
      Enum.map(faces, &font_face(&1, design.fonts)),
      Enum.map(classes, &rule(scope, &1))
    ]
    |> List.flatten()
    |> Enum.join("\n")
  end

  defp variables(tokens),
    do: tokens |> Enum.sort() |> Enum.map_join(";", fn {name, value} -> "--#{name}:#{value}" end)

  # A font named in this module, from ehos_design's priv directory.
  # sobelow_skip ["Traversal.FileModule"]
  defp font_face({family, weight}, fonts) do
    {name, file} = @faces[{family, weight}]
    data = fonts |> Path.join(file) |> File.read!() |> Base.encode64()

    "@font-face{font-family:\"#{name}\";font-weight:#{weight};font-style:normal;" <>
      "src:url(data:font/woff2;base64,#{data}) format(\"woff2\")}"
  end

  defp rule(scope, class) do
    {declarations, font} = @skin[class]

    font =
      case font do
        {family, weight, size} -> "font: #{weight} #{size}px var(--#{family})"
        nil -> nil
      end

    body = [declarations, font] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join("; ")
    "#{scope} .#{class}{#{body}}"
  end

  defp serialize(element(name: name, attributes: attrs, content: content), depth) do
    indent = String.duplicate("  ", depth)
    open = [indent, "<", Atom.to_string(name), attributes(Enum.map(attrs, &pair/1))]
    children = for element() = child <- content, do: child
    text = text_of(content)

    close = ["</", Atom.to_string(name), ">\n"]

    cond do
      children == [] and text == "" ->
        [open, "/>\n"]

      children == [] ->
        [open, ">", escape(text), close]

      # Text beside elements, as in a <text> with a <tspan>, keeps its order on one line.
      Enum.any?(content, &text_node?/1) ->
        [open, ">", Enum.map(content, &inline/1), close]

      true ->
        [open, ">\n", Enum.map(children, &serialize(&1, depth + 1)), indent, close]
    end
  end

  defp serialize(_text_or_comment, _depth), do: []

  defp text_node?(text(value: value)), do: String.trim(List.to_string(value)) != ""
  defp text_node?(_other), do: false

  defp inline(element(name: name, attributes: attrs, content: content)) do
    tag = Atom.to_string(name)

    [
      "<",
      tag,
      attributes(Enum.map(attrs, &pair/1)),
      ">",
      Enum.map(content, &inline/1),
      "</",
      tag,
      ">"
    ]
  end

  defp inline(text(value: value)), do: escape(List.to_string(value))
  defp inline(_comment), do: []

  defp attributes(pairs),
    do: Enum.map(pairs, fn {name, value} -> [" ", name, "=\"", escape(value), "\""] end)

  @doc "Text and attribute values escaped for XML."
  @spec escape(String.t()) :: String.t()
  def escape(value) do
    value
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
  end

  ## The pages

  @doc """
  What the pages get wrong about the diagrams: an image a page links that does not exist, an
  output no page links, a Mermaid block in any page but the top one, which keeps its own until
  it is rewritten.
  """
  @spec page_problems([Path.t()], Path.t()) :: [String.t()]
  # This repository's pages and outputs, or a test's, never a path from a request.
  # sobelow_skip ["Traversal.FileModule"]
  def page_problems(pages, outputs) do
    linked =
      for page <- pages,
          [target] <-
            Regex.scan(~r/!\[[^\]]*\]\(([^)\s]+\.svg)\)/, File.read!(page),
              capture: :all_but_first
            ),
          do: {page, Path.expand(target, Path.dirname(page))}

    missing =
      for {page, target} <- linked,
          not File.exists?(target),
          do: "#{page} links #{Path.relative_to_cwd(target)}, which does not exist"

    linked_targets = MapSet.new(linked, &elem(&1, 1))

    unlinked =
      for output <- outputs |> Path.join("*.svg") |> Path.wildcard() |> Enum.sort(),
          not MapSet.member?(linked_targets, Path.expand(output)),
          do: "#{output} is linked from no page"

    mermaid =
      for page <- pages,
          page != @glossary,
          File.read!(page) =~ ~r/^```mermaid/m,
          do: "#{page} holds a Mermaid block (D-107)"

    missing ++ unlinked ++ mermaid
  end

  @doc "The pages that may link diagrams: the top page and every page under `docs/architecture/`."
  @spec pages() :: [Path.t()]
  def pages, do: [@glossary | Path.wildcard("docs/architecture/**/*.md")]
end
