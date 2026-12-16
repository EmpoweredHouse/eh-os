defmodule Mix.Tasks.Ehos.Chart.Check do
  @shortdoc "Lints, tests and validates the distribution chart"

  @moduledoc """
  Checks the distribution chart in `deploy/charts/ehos`.

      $ mix ehos.chart.check

  It runs `helm lint`, the chart's own tests (`helm unittest`), validates every rendered object
  with `kubeconform`, fails when the generated `README.md` differs from what `helm-docs` would
  write, and fails when a pod of the chart or of the operator does not request what the reference
  installation measurably uses (D-241). It changes nothing, and runs in `mix check`. It compiles
  eh-os first, whose functions give the operator's pods.

  See `Ehos.Dev.Chart` for the checks themselves; `mix ehos.chart.setup` installs the helm-unittest
  plugin they need.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Chart

  @requirements ["compile"]

  @impl Mix.Task
  def run(_args) do
    checks = Chart.check()

    Enum.each(checks, fn
      {:ok, _name, message} -> Mix.shell().info([:green, "ok   ", :reset, message])
      {:error, name, message} -> Mix.shell().error([:red, "fail ", :reset, name, ": ", message])
    end)

    case Enum.count(checks, &match?({:error, _, _}, &1)) do
      0 -> :ok
      failed -> Mix.raise("#{failed} of #{length(checks)} chart checks failed; see above")
    end
  end
end
