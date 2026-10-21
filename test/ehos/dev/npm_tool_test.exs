defmodule Ehos.Dev.NpmToolTest do
  use ExUnit.Case, async: true

  import Mox

  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.NpmTool

  setup :verify_on_exit!

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    tool = Path.join(tmp_dir, "tool")
    File.mkdir_p!(tool)
    File.write!(Path.join(tool, "package.json"), ~s({"dependencies": {}}))
    File.write!(Path.join(tool, "package-lock.json"), ~s({"lockfileVersion": 3}))
    install = Path.join(tmp_dir, "installed")
    %{tool: tool, install: install, binary: Path.join([install, "bin", "tool"])}
  end

  # What `npm ci --prefix <dir>` leaves behind: the tool's binary.
  defp installed(args) do
    [prefix] = for {"--prefix", dir} <- Enum.zip(args, tl(args) ++ [nil]), do: dir
    File.mkdir_p!(Path.join(prefix, "bin"))
    File.write!(Path.join([prefix, "bin", "tool"]), "")
    {"added 1 package", 0}
  end

  test "installs once from the lock file, and again only when a package file changes",
       %{tool: tool, install: install, binary: binary} do
    expect(CommandRunnerMock, :run, 2, fn "npm", args -> installed(args) end)

    assert :ok = NpmTool.install(CommandRunnerMock, tool, install, binary)
    assert File.exists?(binary)
    # Nothing is left of the directory it was made in.
    assert Path.wildcard(install <> ".*") == []

    # The same files: npm is not run again (the mock allows two runs in all).
    assert :ok = NpmTool.install(CommandRunnerMock, tool, install, binary)

    File.write!(Path.join(tool, "package-lock.json"), ~s({"lockfileVersion": 3, "x": 1}))
    assert :ok = NpmTool.install(CommandRunnerMock, tool, install, binary)
  end

  test "installs again when the binary is gone", %{tool: tool, install: install, binary: binary} do
    expect(CommandRunnerMock, :run, 2, fn "npm", args -> installed(args) end)

    assert :ok = NpmTool.install(CommandRunnerMock, tool, install, binary)
    File.rm!(binary)
    assert :ok = NpmTool.install(CommandRunnerMock, tool, install, binary)
    assert File.exists?(binary)
  end

  test "says why when npm ci fails, and leaves nothing half made",
       %{tool: tool, install: install, binary: binary} do
    expect(CommandRunnerMock, :run, fn "npm", _args -> {"ERR! integrity", 1} end)

    assert {:error, message} = NpmTool.install(CommandRunnerMock, tool, install, binary)
    assert message =~ "`npm ci` exited with 1"
    assert message =~ "ERR! integrity"
    refute File.exists?(install)
    assert Path.wildcard(install <> ".*") == []
  end

  test "names Node.js when npm is not installed", %{tool: tool, install: install, binary: binary} do
    expect(CommandRunnerMock, :run, fn "npm", _args -> {:error, :not_found} end)

    assert {:error, message} = NpmTool.install(CommandRunnerMock, tool, install, binary)
    assert message =~ "`npm` is not installed"
    assert message =~ ".tool-versions"
  end
end
