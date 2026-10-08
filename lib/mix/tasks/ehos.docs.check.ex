defmodule Mix.Tasks.Ehos.Docs.Check do
  @shortdoc "Lints the repository's Markdown as CI's Docs job does"

  @moduledoc """
  Lints every Markdown file the repository's `.markdownlint-cli2.jsonc` names, with the
  `markdownlint-cli2` that `tools/markdownlint/package-lock.json` pins (#278).

      $ mix ehos.docs.check

  It needs Node.js, at the version in `.tool-versions`; the first run installs the tool into
  `_build`. It changes nothing in the repository, and runs in `mix check`. See `Ehos.Dev.Markdown`.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Markdown

  @impl Mix.Task
  def run(_args) do
    case Markdown.check() do
      {:ok, message} -> Mix.shell().info([:green, "ok   ", :reset, message])
      {:error, message} -> Mix.raise(message)
    end
  end
end
