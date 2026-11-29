defmodule Ehos.Dev.Progress do
  @moduledoc """
  Prints what a long task of the developer tools says while it runs, on the Mix shell: each
  `t:EhosPlatform.Report.event/0`, whether `ehos_platform` gives it or these tools' own steps do.
  A step and a wait follow `==> `, a warning follows `! ` with its explanation indented under it,
  and what another program printed is dimmed and indented under that program's name.
  """

  @doc """
  The line `event` prints, as ANSI data for `Mix.shell().info/1`.

      iex> Ehos.Dev.Progress.line({:step, "Creating the cluster ehos"})
      [:cyan, "==> ", :reset, "Creating the cluster ehos"]

      iex> Ehos.Dev.Progress.line({:waiting, "Waiting for EHOS", 120_000})
      [:cyan, "==> ", :reset, "Waiting for EHOS", " (2 min)"]
  """
  @spec line(EhosPlatform.Report.event()) :: IO.ANSI.ansidata()
  def line({:step, text}), do: [:cyan, "==> ", :reset, text]
  def line({:waiting, text, elapsed}) when elapsed < 60_000, do: [:cyan, "==> ", :reset, text]

  def line({:waiting, text, elapsed}),
    do: [:cyan, "==> ", :reset, text, " (#{div(elapsed, 60_000)} min)"]

  def line({:warning, head, nil}), do: [:yellow, "! ", :reset, head]

  def line({:warning, head, explanation}),
    do: [:yellow, "! ", :reset, head, "\n", indented(explanation)]

  def line({:tool_output, tool, text}),
    do: [:faint, tool, " printed:\n", indented(String.trim_trailing(text)), :reset]

  @doc "Prints `event` on the Mix shell, as `line/1` gives it."
  @spec print(EhosPlatform.Report.event()) :: :ok
  def print(event), do: Mix.shell().info(line(event))

  defp indented(text), do: text |> String.split("\n") |> Enum.map_join("\n", &("  " <> &1))
end
