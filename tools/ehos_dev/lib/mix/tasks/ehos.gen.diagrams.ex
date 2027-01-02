defmodule Mix.Tasks.Ehos.Gen.Diagrams do
  @shortdoc "Generates the architecture's diagrams from their sources"

  @moduledoc """
  Writes each diagram in `docs/architecture/diagrams/` into `docs/architecture/img/`, in
  `ehos_design`'s colours and fonts, light and dark, with the fonts' licences beside them (D-107),
  by ehos-tools' `ehos_diagrams` package with eh-os's vocabulary (D-153).

      $ mix ehos.gen.diagrams          # writes the outputs, and the pages' generated regions
      $ mix ehos.gen.diagrams --check  # fails if an output differs from its source, a generated
                                       # region from maturity.yml, or a source, a page or
                                       # maturity.yml breaks a rule, a summary page leaves out
                                       # a role of EHOS's image, or a document under docs/ holds
                                       # a Mermaid block

  `--sources` and `--out` read and write other directories, and `--skip-pages` leaves the pages
  out, for a test.

  `mix check` runs the `--check` form, so an output edited by hand, left behind by its source, or
  linked from no page fails CI, and so does a concept's Maturity, Records or Known gaps line, or an
  area page's table, edited by hand. See `Ehos.Dev.Diagrams`, `Ehos.Dev.Maturity`,
  `Ehos.Dev.Parts` and `EhosDiagrams`.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Diagrams
  alias Ehos.Dev.Maturity
  alias Ehos.Dev.Parts
  alias EhosDiagrams.Generator

  @impl Mix.Task
  def run(args) do
    {opts, _args} =
      OptionParser.parse!(args,
        strict: [check: :boolean, sources: :string, out: :string, skip_pages: :boolean]
      )

    # The vocabulary is read by Ehos.Dev.Diagrams and Ehos.Dev.Maturity: compile them, so an edit
    # to either is what the outputs show.
    Mix.Task.run("compile")

    # The package refuses sources and outputs outside the current directory, and an output names
    # its source relative to it, so the diagrams are made from the checkout's root (D-159), with
    # the directories a caller names read from where it runs.
    opts =
      Enum.map(opts, fn
        {key, dir} when key in [:sources, :out] -> {key, Path.expand(dir)}
        option -> option
      end)

    File.cd!(Ehos.Dev.root(), fn -> generate(opts) end)
  end

  defp generate(opts) do
    out = Keyword.get(opts, :out, Diagrams.outputs())

    wanted =
      case Diagrams.render(Keyword.get(opts, :sources, Diagrams.sources()), out) do
        {:ok, wanted} -> wanted
        {:error, refused} -> Mix.raise(Enum.join(refused, "\n"))
      end

    orphans = orphans(wanted, out)

    # Writing removes an output whose source is gone; checking reports it.
    if opts[:check], do: check(wanted), else: Generator.write(wanted, orphans)
    orphans = if opts[:check], do: orphans, else: []

    # The pages, the badges they show (D-106) and the parts they name (D-258), unless a test renders elsewhere.
    pages =
      if opts[:skip_pages],
        do: [],
        else: Diagrams.page_problems(out) ++ maturity(opts[:check]) ++ Parts.problems()

    count = Enum.count(wanted, fn {path, _svg} -> String.ends_with?(path, ".svg") end)

    case Enum.map(orphans, &"#{&1} has no source") ++ pages do
      [] -> Mix.shell().info("#{count} diagrams in #{out} are up to date")
      problems -> Mix.raise(Enum.join(problems, "\n"))
    end
  end

  defp check(wanted) do
    case Generator.stale(wanted) do
      [] ->
        :ok

      stale ->
        Mix.raise(
          "#{Enum.join(stale, ", ")} differ from their sources. Run `mix ehos.gen.diagrams` and commit them."
        )
    end
  end

  # Every SVG file in the outputs' directory that no source writes, made by hand or not: the
  # directory holds only outputs, so a diagram cannot skip the checks by being drawn there. The
  # package's own orphans/2 counts only files it generated.
  # Compared expanded, since the wildcard drops a "./" that the outputs' paths keep.
  defp orphans(wanted, out) do
    written = MapSet.new(Map.keys(wanted), &Path.expand/1)

    for output <- out |> Path.join("*.svg") |> Path.wildcard() |> Enum.sort(),
        not MapSet.member?(written, Path.expand(output)),
        do: output
  end

  # Writing fills each page's generated region first; checking reports a stale one.
  defp maturity(check?) do
    case Maturity.read() do
      {:ok, yaml} -> if check?, do: Maturity.problems(yaml), else: Maturity.write(yaml)
      {:error, reason} -> [reason]
    end
  end
end
