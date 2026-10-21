defmodule Ehos.Dev.MarkdownTest do
  use ExUnit.Case, async: true

  import Mox

  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.Markdown

  setup :verify_on_exit!

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    tool = Path.join(tmp_dir, "tool")
    File.mkdir_p!(tool)
    File.write!(Path.join(tool, "package.json"), ~s({"dependencies": {}}))
    File.write!(Path.join(tool, "package-lock.json"), ~s({"lockfileVersion": 3}))
    %{opts: [runner: CommandRunnerMock, root: tmp_dir, tool: tool, build: tmp_dir], tool: tool}
  end

  # What `npm ci --prefix <dir>` leaves behind: the binary the check then runs.
  defp installed(args) do
    [prefix] = for {"--prefix", dir} <- Enum.zip(args, tl(args) ++ [nil]), do: dir
    bin = Path.join([prefix, "node_modules", ".bin", "markdownlint-cli2"])
    File.mkdir_p!(Path.dirname(bin))
    File.write!(bin, "")
    {"added 60 packages", 0}
  end

  test "installs the pinned tool once, from its lock file, then lints with the configuration",
       %{opts: opts, tmp_dir: tmp_dir} do
    test_pid = self()

    expect(CommandRunnerMock, :run, fn "npm", args ->
      send(test_pid, {:npm, args})
      installed(args)
    end)

    expect(CommandRunnerMock, :run_in, 2, fn dir, binary, args ->
      send(test_pid, {:lint, dir, binary, args})
      {"Summary: 0 issues in 0 files", 0}
    end)

    assert {:ok, _message} = Markdown.check(opts)
    assert_received {:npm, ["ci", "--prefix", _install, "--ignore-scripts", "--no-audit" | _]}
    # In the repository's root, where its configuration is, whatever the caller's directory.
    assert_received {:lint, dir, binary, ["**/*.md"]}
    assert dir == Path.expand(tmp_dir)
    # From the install renamed into place, with nothing left of the directory it was made in.
    assert binary ==
             Path.join([
               tmp_dir,
               "markdownlint",
               "node_modules",
               ".bin",
               "markdownlint-cli2"
             ])

    assert Path.wildcard(Path.join(tmp_dir, "markdownlint.*")) == []
    assert String.ends_with?(binary, "node_modules/.bin/markdownlint-cli2")

    # Installed for this lock file: the next run only lints.
    assert {:ok, _message} = Markdown.check(opts)
    refute_received {:npm, _args}
  end

  test "installs again when package.json or its lock file changes",
       %{opts: opts, tool: tool} do
    test_pid = self()

    stub(CommandRunnerMock, :run, fn
      "npm", args ->
        send(test_pid, :npm)
        installed(args)

      _binary, _args ->
        flunk("the lint runs in the repository's root")
    end)

    stub(CommandRunnerMock, :run_in, fn _dir, _binary, _args -> {"", 0} end)

    assert {:ok, _} = Markdown.check(opts)
    File.write!(Path.join(tool, "package-lock.json"), ~s({"lockfileVersion": 3, "x": 1}))
    assert {:ok, _} = Markdown.check(opts)
    # A package.json changed without its lock file is installed again too, where `npm ci` says so.
    File.write!(Path.join(tool, "package.json"), ~s({"dependencies": {"x": "1"}}))
    assert {:ok, _} = Markdown.check(opts)

    for _run <- 1..3, do: assert_received(:npm)
  end

  test "shows the findings, not the files it looked at", %{opts: opts} do
    stub(CommandRunnerMock, :run, fn "npm", args -> installed(args) end)

    stub(CommandRunnerMock, :run_in, fn _dir, _binary, _args ->
      {"Finding: **/*.md\nLinting: 95 files\nSummary: 1 issue in 1 file\n" <>
         "guide/a.md:9:1 error MD018/no-missing-space-atx No space after hash\n" <>
         "guide/a.md:12 warning MD040/fenced-code-language Fenced code blocks should have a language",
       1}
    end)

    assert {:error, message} = Markdown.check(opts)
    assert message =~ "guide/a.md:9:1 error MD018" and message =~ "guide/a.md:12 warning MD040"
    refute message =~ "Linting: 95 files"
  end

  test "shows why npm ci failed, and installs again on the next run", %{opts: opts} do
    test_pid = self()

    stub(CommandRunnerMock, :run, fn
      "npm", args ->
        send(test_pid, :npm)

        case Process.get(:npm_tries, 0) do
          0 ->
            Process.put(:npm_tries, 1)
            {"npm error code EINTEGRITY", 1}

          _again ->
            installed(args)
        end

      _binary, _args ->
        flunk("the lint runs in the repository's root")
    end)

    stub(CommandRunnerMock, :run_in, fn _dir, _binary, _args -> {"", 0} end)

    assert {:error, message} = Markdown.check(opts)
    assert message =~ "`npm ci` exited with 1" and message =~ "EINTEGRITY"
    assert {:ok, _} = Markdown.check(opts)
    assert_received :npm
    assert_received :npm
  end

  test "says how to get Node.js when npm is missing", %{opts: opts} do
    stub(CommandRunnerMock, :run, fn "npm", _args -> {:error, :not_found} end)

    assert {:error, message} = Markdown.check(opts)
    assert message =~ "Node.js" and message =~ ".tool-versions"
  end

  test "shows the whole output when a failed run names no finding", %{opts: opts} do
    stub(CommandRunnerMock, :run, fn "npm", args -> installed(args) end)

    stub(CommandRunnerMock, :run_in, fn _dir, _binary, _args ->
      {"Error: cannot read config", 2}
    end)

    assert {:error, message} = Markdown.check(opts)
    assert message =~ "markdownlint-cli2 exited with 2"
    assert message =~ "Error: cannot read config"
  end

  test "says how to get Node.js when the installed tool cannot be run", %{opts: opts} do
    stub(CommandRunnerMock, :run, fn "npm", args -> installed(args) end)
    stub(CommandRunnerMock, :run_in, fn _dir, _binary, _args -> {:error, :not_found} end)

    assert {:error, message} = Markdown.check(opts)
    assert message =~ "`markdownlint-cli2` is not installed"
  end
end
