defmodule Ehos.Dev.PlaywrightTest do
  use ExUnit.Case, async: true

  import Mox

  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.Playwright

  setup :verify_on_exit!

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    tool = Path.join([tmp_dir, "tools", "playwright"])
    File.mkdir_p!(tool)
    File.write!(Path.join(tool, "package.json"), ~s({"dependencies": {}}))
    File.write!(Path.join(tool, "package-lock.json"), ~s({"lockfileVersion": 3}))
    %{opts: [runner: CommandRunnerMock, root: tmp_dir, build: Path.join(tmp_dir, "_build")]}
  end

  # What `npm ci --prefix <dir>` leaves behind: Playwright's command line.
  defp installed(args) do
    [prefix] = for {"--prefix", dir} <- Enum.zip(args, tl(args) ++ [nil]), do: dir
    cli = Path.join([prefix, "node_modules", "playwright", "cli.js"])
    File.mkdir_p!(Path.dirname(cli))
    File.write!(cli, "")
    {"added 2 packages", 0}
  end

  test "installs the pinned Playwright once, and its Chromium's headless shell into _build",
       %{opts: opts, tmp_dir: tmp_dir} do
    test_pid = self()

    expect(CommandRunnerMock, :run, fn "npm", args -> installed(args) end)

    expect(CommandRunnerMock, :run_env, 2, fn "node", args, env ->
      send(test_pid, {:browser, args, env})
      {"", 0}
    end)

    build = Path.join(tmp_dir, "_build")
    cli = Path.join([build, "playwright", "node_modules", "playwright", "cli.js"])
    browsers = Path.join(build, "playwright-browsers")

    assert {:ok, %{cli: ^cli, browsers: ^browsers} = installed} = Playwright.install(opts)
    assert_received {:browser, [^cli, "install", "--only-shell", "chromium"], env}
    # From Playwright's own host, whatever the caller's environment names.
    assert [{"PLAYWRIGHT_BROWSERS_PATH", ^browsers} | unset] = env

    assert Enum.sort(unset) ==
             Enum.sort(
               for name <- ~w(PLAYWRIGHT_DOWNLOAD_HOST PLAYWRIGHT_CHROMIUM_DOWNLOAD_HOST
                              npm_config_playwright_download_host
                              npm_config_playwright_chromium_download_host
                              npm_package_config_playwright_download_host
                              npm_package_config_playwright_chromium_download_host
                              NODE_TLS_REJECT_UNAUTHORIZED NODE_EXTRA_CA_CERTS),
                   do: {name, nil}
             )

    assert Playwright.env(installed) == %{"PLAYWRIGHT_BROWSERS_PATH" => browsers}

    # The second run installs no package again, and asks Playwright for what is missing only.
    assert {:ok, _installed} = Playwright.install(opts)
    assert_received {:browser, [^cli, "install", "--only-shell", "chromium"], _env}
  end

  test "says why when the browser cannot be downloaded", %{opts: opts} do
    expect(CommandRunnerMock, :run, fn "npm", args -> installed(args) end)
    expect(CommandRunnerMock, :run_env, fn "node", _args, _env -> {"download failed", 1} end)

    assert {:error, message} = Playwright.install(opts)
    assert message =~ "`playwright install --only-shell chromium` exited with 1"
    assert message =~ "download failed"
  end

  test "downloads no browser when Playwright itself cannot be installed", %{opts: opts} do
    expect(CommandRunnerMock, :run, fn "npm", _args -> {"ERR! integrity", 1} end)

    assert {:error, message} = Playwright.install(opts)
    assert message =~ "`npm ci` exited with 1"
  end

  test "names Node.js when it is not installed", %{opts: opts} do
    expect(CommandRunnerMock, :run, fn "npm", args -> installed(args) end)
    expect(CommandRunnerMock, :run_env, fn "node", _args, _env -> {:error, :not_found} end)

    assert {:error, message} = Playwright.install(opts)
    assert message =~ "`node` is not installed"
  end
end
