defmodule Mix.Tasks.Ehos.Gen.Diagrams do
  @shortdoc "Generates the architecture's diagrams from their sources"

  @moduledoc """
  Writes each diagram in `docs/architecture/diagrams/` into `docs/architecture/img/`, in
  `ehos_design`'s colours and fonts, light and dark, with the fonts' licences beside them (D-107).

      $ mix ehos.gen.diagrams          # writes the outputs, and the pages' generated regions
      $ mix ehos.gen.diagrams --check  # fails if an output differs from its source, a generated
                                       # region from maturity.yml, or a source, a page or
                                       # maturity.yml breaks a rule, or a document under docs/
                                       # holds a Mermaid block

  `--sources` and `--out` read and write other directories, and `--skip-pages` leaves the pages
  out, for a test.

  `mix check` runs the `--check` form, so an output edited by hand, left behind by its source, or
  linked from no page fails CI, and so does a concept's Maturity, Records or Known gaps line, or an
  area page's table, edited by hand. See `Ehos.Dev.Diagrams` and `Ehos.Dev.Maturity`.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Diagrams
  alias Ehos.Dev.Maturity

  @impl Mix.Task
  def run(args) do
    {opts, _args} =
      OptionParser.parse!(args,
        strict: [check: :boolean, sources: :string, out: :string, skip_pages: :boolean]
      )

    # The skin is in Ehos.Dev.Diagrams: compile it, so an edit to it is what the outputs show.
    Mix.Task.run("compile")
    sources = Keyword.get(opts, :sources, Diagrams.sources())
    out = Keyword.get(opts, :out, Diagrams.outputs())
    design = Diagrams.design()

    rendered = render(sources, out, design)

    licences =
      Map.new(Diagrams.licences(), &{Path.join(out, &1), File.read!(Path.join(design.fonts, &1))})

    wanted = Map.merge(rendered, licences)
    orphans = orphans(rendered, out)

    # Writing removes an output whose source is gone; checking reports it.
    if opts[:check], do: check(wanted), else: write(wanted, out, orphans)
    orphans = if opts[:check], do: orphans, else: []

    # The pages, and the badges they show (D-106), unless a test renders elsewhere.
    pages =
      if opts[:skip_pages],
        do: [],
        else:
          Diagrams.page_problems(Diagrams.pages(), out) ++
            Diagrams.mermaid_problems(Diagrams.documents()) ++ maturity(opts[:check])

    case Enum.map(orphans, &"#{&1} has no source") ++ pages do
      [] -> Mix.shell().info("#{map_size(rendered)} diagrams in #{out} are up to date")
      problems -> Mix.raise(Enum.join(problems, "\n"))
    end
  end

  # Each source's output by its path, or a failure naming everything a source holds that is refused.
  defp render(sources, out, design) do
    vocabulary = Diagrams.vocabulary()

    results =
      for source <- sources |> Path.join("*.svg") |> Path.wildcard() |> Enum.sort() do
        id = Path.basename(source, ".svg")
        {id, Diagrams.render(File.read!(source), id, design, vocabulary)}
      end

    case for {id, {:error, reasons}} <- results,
             reason <- reasons,
             do: "#{sources}/#{id}.svg holds #{reason}" do
      [] -> for {id, {:ok, svg}} <- results, into: %{}, do: {Path.join(out, id <> ".svg"), svg}
      refused -> Mix.raise(Enum.join(refused, "\n"))
    end
  end

  defp check(wanted) do
    stale = for {path, content} <- Enum.sort(wanted), File.read(path) != {:ok, content}, do: path

    if stale != [] do
      Mix.raise(
        "#{Enum.join(stale, ", ")} differ from their sources. Run `mix ehos.gen.diagrams` and commit them."
      )
    end

    :ok
  end

  defp write(wanted, out, orphans) do
    File.mkdir_p!(out)
    Enum.each(orphans, &File.rm!/1)

    Enum.each(wanted, fn {path, content} ->
      if File.read(path) != {:ok, content}, do: File.write!(path, content)
    end)
  end

  defp orphans(rendered, out) do
    for output <- out |> Path.join("*.svg") |> Path.wildcard() |> Enum.sort(),
        not Map.has_key?(rendered, output),
        do: output
  end

  # Writing fills each page's generated region first; checking reports a stale one.
  defp maturity(check?) do
    case Maturity.read() do
      {:ok, yaml} ->
        unless check?, do: write_pages(yaml)
        Maturity.problems(yaml)

      {:error, reason} ->
        [reason]
    end
  end

  defp write_pages(yaml) do
    {filled, _unreadable} = Maturity.pages(yaml)

    Enum.each(filled, fn {page, text} ->
      if File.read!(page) != text, do: File.write!(page, text)
    end)
  end
end
