defmodule Ehos.Dev.MarkdownTest do
  use ExUnit.Case, async: true

  import Hammox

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
    # From the install renamed into place under its files' digest, with nothing left of the
    # directory it was made in.
    assert binary ==
             Path.join([tmp_dir, "markdownlint", digest(opts), "node_modules", ".bin"]) <>
               "/markdownlint-cli2"

    assert File.ls!(Path.join(tmp_dir, "markdownlint")) == [digest(opts)]

    # Installed for this lock file: the next run only lints.
    assert {:ok, _message} = Markdown.check(opts)
    refute_received {:npm, _args}
  end

  # The name an install of the tool's package files is made under: their digest, each file's
  # length before it.
  defp digest(opts) do
    ["package.json", "package-lock.json"]
    |> Enum.map(&File.read!(Path.join(opts[:tool], &1)))
    |> Enum.map(&[<<byte_size(&1)::64>>, &1])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  # #845: an install was renamed aside and the new one renamed in, a moment with none, and a
  # failed second rename lost the old one. Each install now has a name of its own.
  @tag evidence: "#845"
  test "never takes an install away while it is in place: a newer one is made beside it",
       %{opts: opts, tool: tool, tmp_dir: tmp_dir} do
    test_pid = self()
    first = Path.join([tmp_dir, "markdownlint", digest(opts)])

    stub(CommandRunnerMock, :run, fn "npm", args ->
      # While the second is being installed, the first is still whole where a check reads it.
      if Process.get(:installed),
        do: send(test_pid, {:first, File.exists?(Path.join(first, ".package-files-sha256"))})

      Process.put(:installed, true)
      installed(args)
    end)

    stub(CommandRunnerMock, :run_in, fn _dir, binary, _args ->
      send(test_pid, {:lint, binary})
      {"", 0}
    end)

    assert {:ok, _} = Markdown.check(opts)
    File.write!(Path.join(tool, "package-lock.json"), ~s({"lockfileVersion": 3, "x": 1}))
    assert {:ok, _} = Markdown.check(opts)

    assert_received {:first, true}
    second = Path.join([tmp_dir, "markdownlint", digest(opts)])
    assert_received {:lint, _first_binary}
    assert_received {:lint, binary}
    assert String.starts_with?(binary, second <> "/")
    # The first stays an hour, for a check that started on it, and goes on a run after that.
    assert Enum.sort(File.ls!(Path.join(tmp_dir, "markdownlint"))) ==
             Enum.sort([Path.basename(first), digest(opts)])

    File.touch!(Path.join(first, ".package-files-sha256"), System.os_time(:second) - 3_700)
    assert {:ok, _} = Markdown.check(opts)
    assert File.ls!(Path.join(tmp_dir, "markdownlint")) == [digest(opts)]
  end

  test "uses the install another run put in place first, for the same files", %{
    opts: opts,
    tmp_dir: tmp_dir
  } do
    target = Path.join([tmp_dir, "markdownlint", digest(opts)])

    expect(CommandRunnerMock, :run, fn "npm", args ->
      # Another run renames its own install in while this one is installing.
      other = target <> ".other"
      File.mkdir_p!(other)
      _ = installed(["--prefix", other])
      File.write!(Path.join(other, ".package-files-sha256"), digest(opts))
      File.rename!(other, target)
      installed(args)
    end)

    stub(CommandRunnerMock, :run_in, fn _dir, binary, _args ->
      assert String.starts_with?(binary, target <> "/")
      {"", 0}
    end)

    assert {:ok, _} = Markdown.check(opts)
    assert File.ls!(Path.join(tmp_dir, "markdownlint")) == [digest(opts)]
  end

  test "keeps another run's directory while it is young, and removes it once it is left",
       %{opts: opts, tmp_dir: tmp_dir} do
    root = Path.join(tmp_dir, "markdownlint")
    now = System.os_time(:second)
    an_hour_ago = now - 3_700
    # Named by when they were made, which writing into them does not change.
    young = Path.join(root, ".#{String.duplicate("a", 64)}.#{now}.4242.1")
    left = Path.join(root, ".#{String.duplicate("b", 64)}.#{an_hour_ago}.4243.2")
    aside = Path.join(root, ".aside.#{an_hour_ago}.4244.3")
    other = Path.join(root, "not-ours")
    for dir <- [young, left, aside, other], do: File.mkdir_p!(dir)

    # Installs of other files, by when their stamp was written: an hour ago, and now.
    for {name, time} <- [
          {String.duplicate("c", 64), an_hour_ago},
          {String.duplicate("d", 64), now}
        ] do
      stamp = Path.join([root, name, ".package-files-sha256"])
      File.mkdir_p!(Path.dirname(stamp))
      File.write!(stamp, name)
      File.touch!(stamp, time)
    end

    expect(CommandRunnerMock, :run, fn "npm", args -> installed(args) end)
    stub(CommandRunnerMock, :run_in, fn _dir, _binary, _args -> {"", 0} end)

    assert {:ok, _} = Markdown.check(opts)
    # Another run's making it now, another's placed now, and a name this module never makes, stay.
    assert Enum.sort(File.ls!(root)) ==
             Enum.sort([
               digest(opts),
               Path.basename(young),
               "not-ours",
               String.duplicate("d", 64)
             ])
  end

  test "replaces an install left broken under its name, and what an older layout left",
       %{opts: opts, tmp_dir: tmp_dir} do
    root = Path.join(tmp_dir, "markdownlint")
    # An install before #845: the tool at the top.
    File.mkdir_p!(Path.join(root, "node_modules"))
    File.write!(Path.join(root, ".package-files-sha256"), "an older digest")
    # One under the digest with no binary in it.
    File.mkdir_p!(Path.join(root, digest(opts)))
    File.write!(Path.join([root, digest(opts), ".package-files-sha256"]), digest(opts))

    expect(CommandRunnerMock, :run, fn "npm", args -> installed(args) end)
    stub(CommandRunnerMock, :run_in, fn _dir, _binary, _args -> {"", 0} end)

    assert {:ok, _} = Markdown.check(opts)
    assert File.ls!(root) == [digest(opts)]

    assert File.exists?(
             Path.join([root, digest(opts), "node_modules", ".bin", "markdownlint-cli2"])
           )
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
