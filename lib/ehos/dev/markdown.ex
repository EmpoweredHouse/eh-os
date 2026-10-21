defmodule Ehos.Dev.Markdown do
  @moduledoc """
  Checks the repository's Markdown with `markdownlint-cli2` and `.markdownlint-cli2.jsonc`, as
  CI's Docs job does, so `mix check` refuses what that job would before a pull request is opened
  (#278).

  The tool is the version `tools/markdownlint/package-lock.json` pins, the one CI's Docs job runs
  too, installed into `_build` by `Ehos.Dev.NpmTool`. The audit's findings, accepted on 8 October
  2026, each need hostile input that here comes only from this repository, as trusted as its code:

    * `braces` (GHSA-vfj7-8cjw-p6xm, high, no fixed version): a stack exhaustion on deeply nested
      glob patterns, which come from `.markdownlint-cli2.jsonc`;
    * `smol-toml` (GHSA-r4xh-jqrq-34v2, moderate): quadratic parsing of TOML, of which the
      repository has none for the tool to read;
    * `katex` (GHSA-238p-pmpm-9mq7, low): a trust bypass in `$$` math, which the Markdown does not
      use.

  Renovate proposes a newer `markdownlint-cli2` when one comes; what it pulls in changes with it,
  since the lock file is not maintained on its own.
  """

  alias Ehos.Dev.NpmTool
  alias EhosPlatform.CommandRunner

  @typedoc "The outcome of the check, with a sentence a developer can act on."
  @type check :: {:ok | :error, String.t()}

  @tool "tools/markdownlint"

  @doc """
  Installs the pinned `markdownlint-cli2` if it is not installed yet, then lints every Markdown
  file the configuration names.

  ## Options

    * `:runner` — the `EhosPlatform.CommandRunner` to use. Defaults to running real programs.
    * `:root` — the repository, whose configuration and Markdown are linted. Defaults to the
      directory Mix runs in, which is the project's.
    * `:tool` — the directory holding `package.json` and its lock file. Defaults to `#{@tool}`
      under the root.
    * `:build` — where the tool is installed. Defaults to `_build` under the root.
  """
  @spec check(keyword()) :: check()
  def check(opts \\ []) do
    runner = Keyword.get(opts, :runner, CommandRunner.System)
    root = opts |> Keyword.get_lazy(:root, &File.cwd!/0) |> Path.expand()
    tool = Keyword.get(opts, :tool, Path.join(root, @tool))

    install =
      opts
      |> Keyword.get(:build, Path.join(root, "_build"))
      |> Path.join("markdownlint")
      |> Path.expand()

    with :ok <- NpmTool.install(runner, tool, install, binary(install)) do
      lint(runner, root, install)
    end
  end

  # The globs and the ignores are the configuration's, which the tool reads from the directory it
  # runs in: the repository's root, wherever the caller is.
  defp lint(runner, root, install) do
    case runner.run_in(root, binary(install), ["**/*.md"]) do
      {_output, 0} ->
        {:ok, "the Markdown follows .markdownlint-cli2.jsonc"}

      {:error, :not_found} ->
        {:error, NpmTool.not_found("markdownlint-cli2")}

      {output, status} ->
        {:error, "markdownlint-cli2 exited with #{status}:\n" <> findings(output)}
    end
  end

  # The tool prints what it found, after the list of what it looked at.
  defp findings(output) do
    lines = String.split(output, "\n")

    case Enum.filter(lines, &(&1 =~ ~r/:\d+(:\d+)? .*MD\d{3}/)) do
      [] -> output
      found -> Enum.join(found, "\n")
    end
  end

  defp binary(install), do: Path.join([install, "node_modules", ".bin", "markdownlint-cli2"])
end
