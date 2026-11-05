defmodule Mix.Tasks.Ehos.Chart.Setup do
  @shortdoc "Installs the Helm plugin the chart checks need"

  @moduledoc """
  Installs the pinned version of the helm-unittest plugin, which `mix ehos.chart.check` needs.

      $ mix ehos.chart.setup

  asdf pins every other tool (`.tool-versions`), but cannot pin a Helm plugin, so its version is
  pinned in `Ehos.Dev.Chart`. `mix setup` runs this task.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Chart

  @impl Mix.Task
  def run(_args) do
    case Chart.setup() do
      {:ok, message} -> Mix.shell().info(message)
      {:error, message} -> Mix.raise(message)
    end
  end
end
