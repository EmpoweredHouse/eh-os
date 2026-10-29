defmodule Ehos.Dev.Markdown do
  @moduledoc """
  Checks the repository's Markdown with `markdownlint-cli2` and `.markdownlint-cli2.jsonc`, as
  CI's Docs job does, so `mix check` refuses what that job would before a pull request is opened
  (#278).

  The tool is the version `tools/markdownlint/package-lock.json` pins, the one CI's Docs job runs
  too, installed with `npm ci`, which checks every package against the lock file's integrity
  hashes, into `_build`. It is installed again only when `package.json` or the lock file changes,
  so a run needs the network once. Each install is a directory of its own, named by those files'
  digest and renamed into place whole; one is taken away only by renaming it aside first, so a
  check never finds one half made or half removed under its name, and two checks at once do not
  break each other (#845). `npm ci` runs with `--ignore-scripts`, so no package's install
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

  alias EhosPlatform.CommandRunnerImpl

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
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    root = opts |> Keyword.get_lazy(:root, &File.cwd!/0) |> Path.expand()
    tool = Keyword.get(opts, :tool, Path.join(root, @tool))

    install =
      opts
      |> Keyword.get(:build, Path.join(root, "_build"))
      |> Path.join("markdownlint")
      |> Path.expand()

    with {:ok, installed} <- install(runner, tool, install) do
      lint(runner, root, installed)
    end
  end

  # Each install is `install/<digest>`, the package files' digest, which a check reads and none
  # replaces. A new one is made in a directory of its own beside it and renamed into place whole,
  # which is atomic while the name is free, so a check running at the same time never sees one half
  # made, or none (#845); when another run renamed its own in first, for the same files, that one is
  # used. What is left of other runs is removed after an hour (`others_removed/2`), so a check that
  # started on other package files keeps its install that long.
  # The paths are this repository's and its `_build`'s, or a test's temporary directory.
  # sobelow_skip ["Traversal.FileModule"]
  defp install(runner, tool, install) do
    digest = digest(tool)
    installed = Path.join(install, digest)

    if installed?(installed, digest) do
      others_removed(install, digest)
      {:ok, installed}
    else
      # A leading dot keeps it apart from the installs; the time it was made, for others_removed/2.
      staging = Path.join(install, ".#{digest}.#{own_name()}")

      File.mkdir_p!(staging)
      Enum.each(@files, &File.cp!(Path.join(tool, &1), Path.join(staging, &1)))

      result =
        with :ok <- npm_ci(runner, staging),
             :ok <- stamp(Path.join(staging, @stamp), digest),
             :ok <- placed(staging, installed, digest) do
          others_removed(install, digest)
          {:ok, installed}
        end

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

  # A directory is renamed onto a name only while it is free, or holds an empty directory. One there
  # already is another run's install of the same files, used as it is, or one left broken, by hand
  # or by a removal cut short, which is set aside and goes.
  # sobelow_skip ["Traversal.FileModule"]
  defp placed(staging, installed, digest) do
    case File.rename(staging, installed) do
      :ok -> :ok
      {:error, reason} -> taken(staging, installed, digest, reason)
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp taken(staging, installed, digest, reason) do
    cond do
      installed?(installed, digest) ->
        :ok

      File.exists?(installed) ->
        with :ok <- broken_removed(installed, digest), do: placed(staging, installed, digest)

      true ->
        {:error, "#{installed} cannot be made: #{:file.format_error(reason)}"}
    end
  end

  # Set aside in one step, then looked at: another run may have put a good one in place since it
  # was found broken, which goes back, or is left to the run that put it there.
  # sobelow_skip ["Traversal.FileModule"]
  defp broken_removed(installed, digest) do
    aside = Path.join(Path.dirname(installed), ".aside.#{own_name()}")

    case File.rename(installed, aside) do
      :ok ->
        _back = if installed?(aside, digest), do: File.rename(aside, installed)
        # Nothing, when it went back; when it did not, the name is another run's again.
        _removed = File.rm_rf(aside)
        :ok

      # Another run set it aside first.
      {:error, :enoent} ->
        :ok

      {:error, reason} ->
        {:error, "#{installed} cannot be set aside: #{:file.format_error(reason)}"}
    end
  end

  # The time it is made, the OS process, since an integer is unique only within one BEAM and two
  # `mix` runs start at once, and that integer.
  defp own_name,
    do: "#{System.os_time(:second)}.#{System.pid()}.#{System.unique_integer([:positive])}"

  # The name of the install of the package files in `tool`: their digest, each file's length before
  # it, so that no two pairs of files share one. Both files: a package.json changed without its lock
  # file is what `npm ci` refuses, so it is installed again rather than passed over.
  # sobelow_skip ["Traversal.FileModule"]
  defp digest(tool) do
    contents = Enum.map(@files, &File.read!(Path.join(tool, &1)))

    :crypto.hash(:sha256, Enum.map(contents, &[<<byte_size(&1)::64>>, &1]))
    |> Base.encode16(case: :lower)
  end

  # The names this module makes, and nothing else under `install`, an hour after they were made:
  # the installs of other package files, by when they were placed, and what a run cut short left
  # of a directory it was making or setting aside, by the time in its name, which writing into it
  # does not change. Younger, they may be another run's, still in use. What an install before #845
  # left at the top goes at once.
  @before_845 ["node_modules", "package.json", "package-lock.json", @stamp]
  @left_after 3_600

  # sobelow_skip ["Traversal.FileModule"]
  defp others_removed(install, digest) do
    # Best done, on every run: what is left goes on a later one.
    for name <- File.ls!(install), name != digest, removable?(install, name) do
      _set_aside = discarded(Path.join(install, name))
    end

    :ok
  end

  defp removable?(install, name) do
    cond do
      name in @before_845 ->
        true

      name =~ ~r/\A[0-9a-f]{64}\z/ ->
        placed_before?(Path.join(install, name))

      made = Regex.run(~r/\A\.(?:[0-9a-f]{64}|aside)\.(\d+)\.\d+\.\d+\z/, name) ->
        older?(String.to_integer(Enum.at(made, 1)))

      true ->
        false
    end
  end

  # An install's stamp is written just before it is placed.
  # sobelow_skip ["Traversal.FileModule"]
  defp placed_before?(path) do
    case File.lstat(Path.join(path, @stamp), time: :posix) do
      {:ok, %{mtime: mtime}} -> older?(mtime)
      {:error, _reason} -> true
    end
  end

  defp older?(time), do: System.os_time(:second) - time > @left_after

  # Renamed aside first, in one step, so nothing finds a half-removed install under its name,
  # then removed. What cannot be removed stays aside, and goes on a later run, an hour on: the
  # check has its install, and fails on nothing it did not need.
  # sobelow_skip ["Traversal.FileModule"]
  defp discarded(path) do
    aside = Path.join(Path.dirname(path), ".aside.#{own_name()}")

    case File.rename(path, aside) do
      :ok ->
        _removed = File.rm_rf(aside)
        :ok

      {:error, reason} ->
        {:error, "#{path} cannot be set aside: #{:file.format_error(reason)}"}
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
