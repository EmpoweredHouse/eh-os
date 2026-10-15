defmodule Mix.Tasks.Ehos.Gen.Diagrams do
  @shortdoc "Generates the architecture's diagrams from their sources"

  @moduledoc """
  Writes each diagram in `docs/architecture/diagrams/` into `docs/architecture/img/`, in
  `ehos_design`'s colours and fonts, light and dark, with the fonts' licences beside them (D-107).

      $ mix ehos.gen.diagrams          # writes the outputs
      $ mix ehos.gen.diagrams --check  # fails if an output differs from its source, or a source,
                                       # or a page that links a diagram, breaks a rule

  `--sources` and `--out` read and write other directories, and `--skip-pages` leaves the pages
  out, for a test.

  `mix check` runs the `--check` form, so an output edited by hand, left behind by its source, or
  linked from no page fails CI. See `Ehos.Dev.Diagrams`.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Diagrams

  @impl Mix.Task
  def run(args) do
    {opts, _args} =
      OptionParser.parse!(args,
        strict: [check: :boolean, sources: :string, out: :string, skip_pages: :boolean]
      )

    Mix.Task.run("loadpaths")
    sources = Keyword.get(opts, :sources, Diagrams.sources())
    out = Keyword.get(opts, :out, Diagrams.outputs())
    design = Diagrams.design()

    rendered = render(sources, out, design)

    licences =
      Map.new(Diagrams.licences(), &{Path.join(out, &1), File.read!(Path.join(design.fonts, &1))})

    wanted = Map.merge(rendered, licences)
    if opts[:check], do: check(wanted), else: write(wanted, out)

    pages = if opts[:skip_pages], do: [], else: Diagrams.page_problems(Diagrams.pages(), out)

    case orphans(rendered, out) ++ pages do
      [] -> Mix.shell().info("#{map_size(rendered)} diagrams in #{out} are up to date")
      problems -> Mix.raise(Enum.join(problems, "\n"))
    end
  end

  # Each source's output by its path, or a failure naming everything a source holds that is refused.
  defp render(sources, out, design) do
    glossary = Diagrams.glossary()

    results =
      for source <- sources |> Path.join("*.svg") |> Path.wildcard() |> Enum.sort() do
        id = Path.basename(source, ".svg")
        {id, Diagrams.render(File.read!(source), id, design, glossary)}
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

  defp write(wanted, out) do
    File.mkdir_p!(out)

    Enum.each(wanted, fn {path, content} ->
      if File.read(path) != {:ok, content}, do: File.write!(path, content)
    end)
  end

  defp orphans(rendered, out) do
    for output <- out |> Path.join("*.svg") |> Path.wildcard() |> Enum.sort(),
        not Map.has_key?(rendered, output),
        do: "#{output} has no source"
  end
end
