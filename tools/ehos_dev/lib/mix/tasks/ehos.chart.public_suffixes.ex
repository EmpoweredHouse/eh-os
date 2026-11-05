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
    Mix.Task.run("app.config")
    {:ok, _started} = Application.ensure_all_started(:req)

    case Req.get(PublicSuffixes.url(), retry: :transient) do
      {:ok, %Req.Response{status: 200, body: text}} when is_binary(text) ->
        path = Ehos.Dev.path(PublicSuffixes.file_path())
        File.write!(path, PublicSuffixes.file(text, Date.utc_today()))
        Mix.shell().info("Wrote #{PublicSuffixes.file_path()}")

      {:ok, %Req.Response{status: status}} ->
        Mix.raise("#{PublicSuffixes.url()} answered #{status}")

      {:error, exception} ->
        Mix.raise("#{PublicSuffixes.url()}: #{Exception.message(exception)}")
    end
  end
end
