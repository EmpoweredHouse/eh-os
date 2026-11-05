defmodule Mix.Tasks.Ehos.Chart.PublicSuffixes do
  @shortdoc "Writes the chart's copy of the Public Suffix List again"

  @moduledoc """
  Downloads the Public Suffix List and writes the chart's copy of its rules again
  (`Ehos.Dev.PublicSuffixes`), which the chart checks `environments.domains.allowed` against
  (D-155).

      $ mix ehos.chart.public_suffixes

  Run it before a release, and commit the file it writes.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.PublicSuffixes

  @impl Mix.Task
  def run(_args) do
    case PublicSuffixes.update() do
      {:ok, path} -> Mix.shell().info("Wrote #{Path.relative_to_cwd(path)}")
      {:error, message} -> Mix.raise(message)
    end
  end
end
