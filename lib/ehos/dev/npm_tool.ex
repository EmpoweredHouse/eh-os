defmodule Ehos.Dev.NpmTool do
  @moduledoc """
  Installs a Node.js tool eh-os pins in `tools/<name>/`, its `package.json` and lock file, into a
  directory under `_build`, as `Ehos.Dev.Markdown` and `Ehos.Dev.Playwright` run them (#278,
  D-130).

  `npm ci` checks every package against the lock file's integrity hashes, and runs with
  `--ignore-scripts`, so no package's install script runs, and `--no-audit`. The tool is installed
  again only when `package.json` or the lock file changes, so a run needs the network once. A new
  install is renamed into place whole, so two runs at once do not break each other.
  """

  @files ["package.json", "package-lock.json"]
  @stamp ".package-files-sha256"

  @doc """
  Installs the tool whose package files are in `tool` into `install`, unless the files there were
  installed from these ones already and `binary`, a path under `install`, exists. Uses `runner`,
  an `EhosPlatform.CommandRunner`.
  """
  @spec install(module(), Path.t(), Path.t(), Path.t()) :: :ok | {:error, String.t()}
  # The paths are this repository's and its `_build`'s, or a test's temporary directory.
  # sobelow_skip ["Traversal.FileModule"]
  def install(runner, tool, install, binary) do
    # Both files: a package.json changed without its lock file is what `npm ci` refuses, so it is
    # installed again rather than passed over.
    contents = Enum.map(@files, &File.read!(Path.join(tool, &1)))
    digest = :crypto.hash(:sha256, contents) |> Base.encode16(case: :lower)

    if installed?(install, binary, digest) do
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
             do: swap(staging, install, binary, digest)

      _removed = File.rm_rf!(staging)
      result
    end
  end

  @doc "What to say when `program` is not on the PATH."
  @spec not_found(String.t()) :: String.t()
  def not_found(program),
    do:
      "`#{program}` is not installed. Install Node.js at the version in .tool-versions " <>
        "(`asdf install nodejs`); run `mix ehos.doctor` to see what else is missing"

  defp npm_ci(runner, prefix) do
    args = ["ci", "--prefix", prefix, "--ignore-scripts", "--no-audit", "--no-fund"]

    case runner.run("npm", args) do
      {_output, 0} -> :ok
      {:error, :not_found} -> {:error, not_found("npm")}
      {output, status} -> {:error, "`npm ci` exited with #{status}:\n" <> output}
    end
  end

  # The package files' digest beside the installed tool says which ones it came from.
  # sobelow_skip ["Traversal.FileModule"]
  defp installed?(install, binary, digest),
    do: File.read(Path.join(install, @stamp)) == {:ok, digest} and File.exists?(binary)

  # When another run renamed its own install in first, for the same files, that one is used.
  # sobelow_skip ["Traversal.FileModule"]
  defp swap(staging, install, binary, digest) do
    old = "#{staging}.old"
    _moved = File.rename(install, old)

    case File.rename(staging, install) do
      :ok ->
        _removed = File.rm_rf!(old)
        :ok

      {:error, reason} ->
        _removed = File.rm_rf!(old)

        if installed?(install, binary, digest),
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
end
