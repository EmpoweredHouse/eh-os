defmodule Mix.Tasks.Ehos.Mcp.MemoryTest do
  # What the measurement asks of Docker is covered by Ehos.Dev.McpMemoryTest; here, what the task
  # says.
  use ExUnit.Case, async: false

  import Hammox

  alias Ehos.Dev.ClockMock
  alias Ehos.Dev.CommandRunnerMock
  alias Mix.Tasks.Ehos.Mcp.Memory

  setup :verify_on_exit!

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "says what the role used while it started, once started, with its caches full, and while it answered the requests" do
    stub(ClockMock, :sleep, fn _milliseconds -> :ok end)

    stub(CommandRunnerMock, :run, fn
      "docker", ["run" | args] ->
        send(self(), {:run, args})
        {"", 0}

      "docker", ["exec", _name, "cat", "/sys/fs/cgroup/memory.peak"] ->
        {"#{230 * 1_048_576}\n", 0}

      "docker", ["exec", _name, "cat", _stat] ->
        {"anon #{200 * 1_048_576}\n", 0}

      "docker", ["logs", container] ->
        if String.ends_with?(container, "-stub"),
          do: {"ehos-mcp-memory: stub ready\n", 0},
          else: {~s(ehos-mcp-memory: outcomes {"answered":80}\n), 0}

      "docker", ["inspect" | _args] ->
        {"false\n", 0}

      "docker", _args ->
        {"", 0}
    end)

    Memory.run(["ehos:measure", "--cpus", "8"], runner: CommandRunnerMock, clock: ClockMock)

    assert_received {:run, _stub}
    assert_received {:run, role}
    assert "ELIXIR_ERL_OPTIONS=+S 8" in role
    assert_received {:mix_shell, :info, ["Measuring ehos:measure as on a node with 8 CPUs" <> _]}
    assert_received {:mix_shell, :info, [report]}
    assert report =~ "on a node with 8 CPUs"
    assert report =~ "while it starts: 200 MiB at most"
    assert report =~ "with 1000 views and 5000 credentials cached: 200 MiB"

    assert report =~
             "and while it answered 80 requests, 8 at once, each with a 256 KiB body, a 256 KiB view and a 256 KiB answer: 200 MiB at most of its samples"

    assert report =~
             "The most memory of any kind its container held since it started, the fill and the page cache included: 230 MiB"
  end

  test "says why the measurement failed" do
    stub(CommandRunnerMock, :run, fn "docker", _args -> {:error, :not_found} end)

    error =
      assert_raise Mix.Error, fn ->
        Memory.run(["ehos:measure"], runner: CommandRunnerMock, clock: ClockMock)
      end

    assert error.message == "`docker` is not installed"
  end

  test "says how it is run" do
    for args <- [[], ["a", "b"], ["ehos:measure", "--cpus", "0"], ["ehos:measure", "--cpus", "x"]] do
      error = assert_raise Mix.Error, fn -> Memory.run(args) end
      assert error.message == "Usage: mix ehos.mcp.memory <image> [--cpus <count>]"
    end
  end
end
