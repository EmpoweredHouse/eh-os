defmodule Mix.Tasks.Ehos.Doctor do
  @shortdoc "Checks that this machine is ready to develop EHOS"

  @moduledoc """
  Checks that this machine is ready to develop EHOS.

      $ mix ehos.doctor

  It reports whether Docker is running and whether every tool pinned in `.tool-versions` is
  installed at exactly that version, and says how to fix anything that is not. It exits with a
  non-zero status when a check fails, so `mix setup` stops before doing anything that would fail
  less clearly later.

  See `Ehos.Dev.Doctor` for the checks themselves.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Doctor

  @impl Mix.Task
  def run(_args) do
    checks = Doctor.run()

    Enum.each(checks, fn
      {:ok, _name, message} -> Mix.shell().info([:green, "ok   ", :reset, message])
      {:error, _name, message} -> Mix.shell().error([:red, "fail ", :reset, message])
    end)

    case Enum.count(checks, &match?({:error, _, _}, &1)) do
      0 -> :ok
      failed -> Mix.raise("#{failed} of #{length(checks)} checks failed; see above")
    end
  end
end
