defmodule Ehos.Dev.Markdown do
  @moduledoc """
  Checks the repository's Markdown with `markdownlint-cli2` and `.markdownlint-cli2.jsonc`, as
  CI's Docs job does, so `mix check` refuses what that job would before a pull request is opened
  (#278).

  The tool is the version `tools/markdownlint/package-lock.json` pins, the one CI's Docs job runs
  too, installed with `npm ci`, which checks every package against the lock file's integrity
  hashes, into `_build`. It is installed again only when `package.json` or the lock file changes,
  so a run needs the network once. A new install is renamed into place whole, so two checks at
  once do not break each other. `npm ci` runs with `--ignore-scripts`, so no package's install
  script runs, and `--no-audit`. The audit's findings, accepted on 8 October 2026, each need
  hostile input that here comes only from this repository, as trusted as its code:

    * `braces` (GHSA-vfj7-8cjw-p6xm, high, no fixed version): a stack exhaustion on deeply nested
      glob patterns, which come from `.markdownlint-cli2.jsonc`;
    * `smol-toml` (GHSA-r4xh-jqrq-34v2, moderate): quadratic parsing of TOML, of which the
      repository has none for the tool to read;
    * `katex` (GHSA-238p-pmpm-9mq7, low): a trust bypass in `$$` math, which the Markdown does not
      use.

  Renovate proposes a newer `markdownlint-cli2` when one comes; what it pulls in changes with it,
  since the lock file is not maintained on its own.
  """

  alias EhosPlatform.CommandRunner

  @typedoc "The outcome of the check, with a sentence a developer can act on."
  @type check :: {:ok | :error, String.t()}

  @tool "tools/markdownlint"
  @files ["package.json", "package-lock.json"]
  @stamp ".package-files-sha256"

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

    with :ok <- install(runner, tool, install) do
      lint(runner, root, install)
    end
  end

  # The package files' digest beside the installed tool says which ones it came from. A new install
  # is made in a directory of its own and renamed into place, so a check running at the same time
  # never sees one half made or half removed; when another run renamed its own in first, for the
  # same files, that one is used.
  # The paths are this repository's and its `_build`'s, or a test's temporary directory.
  # sobelow_skip ["Traversal.FileModule"]
  defp install(runner, tool, install) do
    # Both files: a package.json changed without its lock file is what `npm ci` refuses, so it is
    # installed again rather than passed over.
    contents = Enum.map(@files, &File.read!(Path.join(tool, &1)))
    digest = :crypto.hash(:sha256, contents) |> Base.encode16(case: :lower)

    if installed?(install, digest) do
      :ok
    else
      # The OS process too: an integer is unique only within one BEAM, and two `mix` runs start
      # at once.
      staging = "#{install}.#{System.pid()}.#{System.unique_integer([:positive])}"
      File.mkdir_p!(staging)
      Enum.each(@files, &File.cp!(Path.join(tool, &1), Path.join(staging, &1)))

      result =
        with :ok <- npm_ci(runner, staging),
             :ok <- stamp(Path.join(staging, @stamp), digest),
             do: swap(staging, install, digest)

      _removed = File.rm_rf!(staging)
      result
    end
  end

  defp npm_ci(runner, prefix) do
    args = ["ci", "--prefix", prefix, "--ignore-scripts", "--no-audit", "--no-fund"]

    case runner.run("npm", args) do
      {_output, 0} -> :ok
      {:error, :not_found} -> {:error, not_found("npm")}
      {output, status} -> {:error, "`npm ci` exited with #{status}:\n" <> output}
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp installed?(install, digest),
    do: File.read(Path.join(install, @stamp)) == {:ok, digest} and File.exists?(binary(install))

  # sobelow_skip ["Traversal.FileModule"]
  defp swap(staging, install, digest) do
    old = "#{staging}.old"
    _moved = File.rename(install, old)

    case File.rename(staging, install) do
      :ok ->
        _removed = File.rm_rf!(old)
        :ok

      {:error, reason} ->
        _removed = File.rm_rf!(old)

        if installed?(install, digest),
          do: :ok,
          else: {:error, "#{install} cannot be replaced: #{:file.format_error(reason)}"}
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp stamp(path, digest) do
    case File.write(path, digest) do
      :ok -> :ok
      {:error, reason} -> {:error, "#{path} cannot be written: #{:file.format_error(reason)}"}
    end
  end

  # The globs and the ignores are the configuration's, which the tool reads from the directory it
  # runs in: the repository's root, wherever the caller is.
  defp lint(runner, root, install) do
    case runner.run_in(root, binary(install), ["**/*.md"]) do
      {_output, 0} ->
        {:ok, "the Markdown follows .markdownlint-cli2.jsonc"}

      {:error, :not_found} ->
        {:error, not_found("markdownlint-cli2")}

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

  defp not_found(program),
    do:
      "`#{program}` is not installed. Install Node.js at the version in .tool-versions " <>
        "(`asdf install nodejs`); run `mix ehos.doctor` to see what else is missing"
end
