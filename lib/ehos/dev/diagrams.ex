defmodule Ehos.Dev.Diagrams do
  @moduledoc """
  The architecture's diagrams (D-107, D-153): hand-laid SVG sources in
  `docs/architecture/diagrams/`, written into `docs/architecture/img/` in `ehos_design`'s colours
  and fonts, light and dark, by ehos-tools' `ehos_diagrams` package.

  The package checks and writes a source; what is eh-os's own is here: where the sources, the
  outputs and the pages are, and the vocabulary a source is held to, the glossary's words and each
  concept's badge from `maturity.yml` (D-106). A source's header names the glossary words its
  labels use and the concept each part stands for (`EhosDiagrams` says how):

      <!-- title: EHOS runs beside the client's applications -->
      <!-- desc: One sentence about what the diagram shows. -->
      <!-- words: application, governance plane, operator -->
      <!-- technical: Kubernetes, eh_os_contract -->
      <!-- verbs: submits, grants -->
      <!-- parts: client = how-a-command-runs, kubernetes = - -->
      <svg viewBox="0 0 1000 680" xmlns="http://www.w3.org/2000/svg"> … </svg>

  A part whose concept is not built carries the badge's class (`m-planned`, `m-open`, …) and a tag
  naming the badge, and a built one neither.
  """

  alias Ehos.Dev.Maturity

  # ehos_diagrams is a dependency in :dev and :test only, which are the only places
  # `mix ehos.gen.diagrams` runs; the release compiles this module without it.
  @compile {:no_warn_undefined, [EhosDiagrams, EhosDiagrams.Generator, EhosDiagrams.Pages]}

  @sources "docs/architecture/diagrams"
  @outputs "docs/architecture/img"
  @top "docs/ARCHITECTURE.md"
  @documents "docs/**/*.md"
  @glossary "docs/architecture/glossary.md"

  # How a part with each badge is outlined (D-106): a built part shows nothing, a decided or
  # building one a solid outline, and the rest less and less of one.
  @treatments %{
    "built" => :none,
    "building" => :solid,
    "decided" => :solid,
    "planned" => :dashed,
    "idea" => :dotted,
    "open" => :muted
  }

  # Where an output says it comes from, as the outputs written before the package said it.
  @origin [generator: "mix ehos.gen.diagrams", record: "D-107"]

  @doc "Where the sources are."
  @spec sources() :: Path.t()
  def sources, do: @sources

  @doc "Where the outputs are written."
  @spec outputs() :: Path.t()
  def outputs, do: @outputs

  @doc """
  Each output by its path, with the fonts' licences, or `{:error, reasons}` naming everything a
  source holds that is refused (`EhosDiagrams.Generator.outputs/5`).
  """
  @spec render(Path.t(), Path.t()) :: {:ok, %{Path.t() => String.t()}} | {:error, [String.t()]}
  def render(sources, outputs) do
    EhosDiagrams.Generator.outputs(sources, outputs, EhosDiagrams.design(), vocabulary(), @origin)
  end

  @doc "The glossary's words, from the table under `glossary.md`'s \"The words\"."
  @spec glossary(Path.t()) :: [String.t()]
  # This repository's glossary, or a test's copy, never a path from a request.
  # sobelow_skip ["Traversal.FileModule"]
  def glossary(page \\ @glossary) do
    section =
      case Regex.split(~r/^## The words$/m, File.read!(page), parts: 2) do
        [_before, section] ->
          section

        _missing ->
          raise "#{page} has no section \"## The words\" to read the glossary from"
      end

    [section | _after] = String.split(section, ~r/^#/m, parts: 2)

    ~r/^\| \*\*([^*]+)\*\*/m
    |> Regex.scan(section, capture: :all_but_first)
    |> Enum.map(fn [word] -> word |> String.replace("`", "") |> String.downcase() end)
  end

  @doc """
  The words a person may never read alone, from the list under `glossary.md`'s opening: each as
  `{word, phrases}`, where a phrase in which the word may appear is quoted before "never" in the
  same line, and the word is quoted after it.
  """
  @spec alone(Path.t()) :: [{String.t(), [String.t()]}]
  # This repository's glossary, or a test's copy, never a path from a request.
  # sobelow_skip ["Traversal.FileModule"]
  def alone(page \\ @glossary) do
    [opening | _words] = String.split(File.read!(page), ~r/^## The words$/m, parts: 2)

    # A bullet with its continuation lines, so a rule survives the text being reflowed.
    bullets =
      ~r/^- .*(?:\n[ \t]+\S.*)*/m
      |> Regex.scan(opening)
      |> Enum.map(fn [bullet] -> String.replace(bullet, ~r/\s+/, " ") end)

    rules =
      for bullet <- bullets,
          [allowed, rest] <- [String.split(bullet, ~r/\bnever (?=")/, parts: 2)] do
        # The word is the first quote after "never"; a quote after a later ";" is allowed again.
        [rule | later] = String.split(rest, ";")

        word =
          case Regex.run(~r/^"([^"]+)"/, rule, capture: :all_but_first) do
            [word] -> word
            nil -> raise "#{page} has a word never read alone with no quoted word: #{bullet}"
          end

        phrases =
          for text <- [allowed | later],
              [phrase] <- Regex.scan(~r/"([^"]+)"/, text, capture: :all_but_first),
              do: String.downcase(phrase)

        {String.downcase(word), phrases}
      end

    if rules == [],
      do: raise("#{page} lists no word a person never reads alone"),
      else: rules
  end

  @doc """
  This repository's vocabulary (`t:EhosDiagrams.vocabulary/0`): the words of `glossary.md`, and
  each concept of `maturity.yml` with its badge, each badge outlined as D-106 says.
  """
  @spec vocabulary(Path.t(), Path.t()) :: EhosDiagrams.vocabulary()
  def vocabulary(glossary \\ @glossary, maturity \\ Maturity.path()) do
    concepts =
      case Maturity.read(maturity) do
        {:ok, %{"concepts" => concepts}} ->
          # A badge of the wrong kind is Ehos.Dev.Maturity's to report; here its concept is unknown.
          for {id, %{"badge" => badge}} <- concepts,
              badge in Maturity.badges(),
              into: %{},
              do: {id, badge}

        {:error, reason} ->
          raise reason
      end

    %{
      words: glossary(glossary),
      alone: alone(glossary),
      concepts: concepts,
      badges: Enum.map(Maturity.badges(), &{&1, Map.fetch!(@treatments, &1)})
    }
  end

  @doc """
  What the pages get wrong about the diagrams: an image a page links that does not exist, an
  output in `outputs` no page links, and a document under `docs/` that holds a Mermaid block.
  """
  @spec page_problems(Path.t()) :: [String.t()]
  def page_problems(outputs \\ @outputs) do
    EhosDiagrams.Pages.problems(pages(), outputs) ++ EhosDiagrams.Pages.mermaid(documents())
  end

  @doc "The pages that may link diagrams: the top page and every page under `docs/architecture/`."
  @spec pages() :: [Path.t()]
  def pages, do: [@top | Path.wildcard("docs/architecture/**/*.md")]

  @doc "Every document under `docs/`, which the Mermaid check reads."
  @spec documents() :: [Path.t()]
  def documents, do: @documents |> Path.wildcard() |> Enum.sort()
end
