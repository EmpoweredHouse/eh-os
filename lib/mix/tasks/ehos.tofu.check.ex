defmodule Mix.Tasks.Ehos.Tofu.Check do
  @shortdoc "Checks the formatting and validity of the OpenTofu modules"

  @moduledoc """
  Checks the OpenTofu modules under `deploy/tofu` (D-77).

      $ mix ehos.tofu.check

  It runs `tofu fmt -check` over every file and `tofu validate` in each root module. It changes
  nothing in the repository, and runs in `mix check`. See `Ehos.Dev.Tofu`.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Tofu

  @impl Mix.Task
  def run(_args) do
    checks = Tofu.check()

    Enum.each(checks, fn
      {:ok, _name, message} -> Mix.shell().info([:green, "ok   ", :reset, message])
      {:error, name, message} -> Mix.shell().error([:red, "fail ", :reset, name, ": ", message])
    end)

    case Enum.count(checks, &match?({:error, _, _}, &1)) do
      0 -> :ok
      failed -> Mix.raise("#{failed} of #{length(checks)} OpenTofu checks failed; see above")
    end
  end
end
