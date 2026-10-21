defmodule Ehos.Dev.Playwright do
  @moduledoc """
  The Playwright the cluster tests drive Chromium with (D-130): the version
  `tools/playwright/package-lock.json` pins, installed into `_build/playwright` by
  `Ehos.Dev.NpmTool`, and the Chromium that version downloads, into `_build/playwright-browsers`
  rather than the user's cache, so that a checkout's browser is the one its Playwright expects and
  CI can cache it by the lock file.

  `playwright install --only-shell chromium` downloads only what is missing, so after the first run
  it needs no network. Playwright checks the download by nothing but TLS, so it is always fetched
  from Playwright's own host: a `PLAYWRIGHT_DOWNLOAD_HOST` in the caller's environment is taken
  out. Renovate proposes a newer `playwright` when one comes; `playwright_ex` asks for 1.64 or
  later.
  """

  alias Ehos.Dev.NpmTool
  alias EhosPlatform.CommandRunner

  @tool "tools/playwright"

  @typedoc "Where the installed Playwright is: its command line, and the browsers it downloaded."
  @type installed :: %{cli: Path.t(), browsers: Path.t()}

  @doc """
  Installs Playwright and its Chromium unless they are installed already.

  ## Options

    * `:runner` — the `EhosPlatform.CommandRunner` to use. Defaults to running real programs.
    * `:root` — the repository. Defaults to the directory Mix runs in.
    * `:build` — where the tool and the browsers go. Defaults to `_build` under the root.
  """
  @spec install(keyword()) :: {:ok, installed()} | {:error, String.t()}
  def install(opts \\ []) do
    runner = Keyword.get(opts, :runner, CommandRunner.System)
    root = opts |> Keyword.get_lazy(:root, &File.cwd!/0) |> Path.expand()
    build = opts |> Keyword.get(:build, Path.join(root, "_build")) |> Path.expand()
    install = Path.join(build, "playwright")
    browsers = Path.join(build, "playwright-browsers")
    cli = Path.join([install, "node_modules", "playwright", "cli.js"])

    with :ok <- NpmTool.install(runner, Path.join(root, @tool), install, cli),
         :ok <- chromium(runner, cli, browsers) do
      {:ok, %{cli: cli, browsers: browsers}}
    end
  end

  @doc "The environment Playwright runs in, so it finds the Chromium `install/1` downloaded."
  @spec env(installed()) :: %{String.t() => String.t()}
  def env(%{browsers: browsers}), do: %{"PLAYWRIGHT_BROWSERS_PATH" => browsers}

  defp chromium(runner, cli, browsers) do
    case runner.run_env("node", [cli, "install", "--only-shell", "chromium"], [
           {"PLAYWRIGHT_BROWSERS_PATH", browsers},
           {"PLAYWRIGHT_DOWNLOAD_HOST", nil},
           {"PLAYWRIGHT_CHROMIUM_DOWNLOAD_HOST", nil}
         ]) do
      {_output, 0} ->
        :ok

      {:error, :not_found} ->
        {:error, NpmTool.not_found("node")}

      {output, status} ->
        {:error, "`playwright install --only-shell chromium` exited with #{status}:\n" <> output}
    end
  end
end
