defmodule Ehos.Dev.McpMemoryTest do
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.ClockMock
  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.McpMemory

  @moduletag :tmp_dir

  setup :verify_on_exit!

  test "reads the most memory while the role starts, what it holds once started, and with its caches full",
       %{tmp_dir: dir} do
    stub(ClockMock, :sleep, fn _milliseconds -> :ok end)
    starting = :counters.new(1, [])

    stub(CommandRunnerMock, :run, fn
      "docker", ["run" | _args] ->
        {"container\n", 0}

      "docker", ["exec", _name, "cat", "/sys/fs/cgroup/memory.stat"] ->
        :counters.add(starting, 1, 1)
        mock_stat(:counters.get(starting, 1))

      "docker", ["exec", _name, "/app/bin/ehos", "rpc", code] ->
        assert code =~ "for i <- 1..1000"
        assert code =~ "for i <- 1..5000"
        {"", 0}

      "docker", ["rm", "--force", _name] ->
        {"", 0}
    end)

    assert McpMemory.measure("ehos:measure",
             runner: CommandRunnerMock,
             clock: ClockMock,
             dir: dir
           ) ==
             {:ok, %{start_peak: 241, started: 220, full: 269}}

    assert File.read!(Path.join(dir, "view.json")) =~ ~s("applications")
  end

  test "removes the container when the role stops before it is measured", %{tmp_dir: dir} do
    stub(ClockMock, :sleep, fn _milliseconds -> :ok end)

    expect(CommandRunnerMock, :run, fn "docker", ["run" | _args] -> {"", 0} end)
    expect(CommandRunnerMock, :run, fn "docker", ["exec" | _args] -> {"anon 1048576\n", 0} end)

    expect(CommandRunnerMock, :run, fn "docker", ["exec" | _args] ->
      {"Error: No such container\n", 1}
    end)

    expect(CommandRunnerMock, :run, fn "docker", ["rm", "--force", _name] -> {"", 0} end)

    assert {:error, "reading the role's memory failed (1):\nError: No such container\n"} =
             McpMemory.measure("ehos:measure",
               runner: CommandRunnerMock,
               clock: ClockMock,
               dir: dir
             )
  end

  test "says when Docker is missing", %{tmp_dir: dir} do
    expect(CommandRunnerMock, :run, 2, fn "docker", _args -> {:error, :not_found} end)

    assert McpMemory.measure("ehos:measure",
             runner: CommandRunnerMock,
             clock: ClockMock,
             dir: dir
           ) ==
             {:error, "`docker` is not installed"}
  end

  test "runs the image as the chart runs the role, with 2 CPUs and distribution on for rpc" do
    args = McpMemory.run_args("ehos-mcp-memory-1", "ehos:measure", "/tmp/m")

    assert ["run", "--detach", "--name", "ehos-mcp-memory-1", "--cpus", "2" | _rest] = args
    assert "EHOS_ROLE=mcp" in args
    assert "ehos:measure" in args

    "EHOS_MCP=" <> settings = Enum.find(args, &String.starts_with?(&1, "EHOS_MCP="))
    assert %{"maxViews" => 1000, "maxCredentials" => 5000} = JSON.decode!(settings)
    assert List.last(args) =~ "RELEASE_DISTRIBUTION=sname"
  end

  test "reads the anonymous memory of a cgroup v2 in MiB" do
    assert McpMemory.parse_anon("file 1\nanon 268435456\nkernel 2\n") == {:ok, 256}
    assert {:error, _no_anon} = McpMemory.parse_anon("cache 1\nrss 2\n")
  end

  # The first read finds no cgroup yet; the role then rises to 241 MiB and settles at 220 MiB;
  # the read after the caches are filled is the 61st.
  defp mock_stat(1), do: {"Error: cgroup not ready\n", 1}
  defp mock_stat(3), do: {"anon #{241 * 1_048_576}\n", 0}
  defp mock_stat(61), do: {"anon #{269 * 1_048_576}\n", 0}
  defp mock_stat(_read), do: {"anon #{220 * 1_048_576}\n", 0}
end
