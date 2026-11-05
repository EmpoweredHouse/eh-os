defmodule Mix.Tasks.Ehos.Chart.PublicSuffixes do
  @shortdoc "Writes the chart's copy of the Public Suffix List again"

  @moduledoc """
  Downloads the Public Suffix List and writes the chart's copy of its rules again
  (`Ehos.Dev.PublicSuffixes`), which the chart checks `environments.domains.allowed` against
  (D-155).

      $ mix ehos.chart.public_suffixes

  Run it before a release, and commit the file it writes.

  ## Options

    * `--from` — a file holding the list, already downloaded, read in place of the published one.
    * `--root` — another directory to write under, for tests.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.PublicSuffixes

  @impl Mix.Task
  def run(args) do
    {opts, _rest} = OptionParser.parse!(args, strict: [from: :string, root: :string])

    case PublicSuffixes.update(opts) do
      {:ok, path} -> Mix.shell().info("Wrote #{Path.relative_to_cwd(path)}")
      {:error, message} -> Mix.raise(message)
    end
  end
end
