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

  test "says what the role used while it started, once started, and with its caches full" do
    stub(ClockMock, :sleep, fn _milliseconds -> :ok end)

    stub(CommandRunnerMock, :run, fn
      "docker", ["exec", _name, "cat", _stat] -> {"anon #{200 * 1_048_576}\n", 0}
      "docker", _args -> {"", 0}
    end)

    Memory.run(["ehos:measure"], runner: CommandRunnerMock, clock: ClockMock)

    assert_received {:mix_shell, :info, [report]}
    assert report =~ "while it starts: 200 MiB at most"
    assert report =~ "with 1000 views and 5000 credentials cached: 200 MiB"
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
    error = assert_raise Mix.Error, fn -> Memory.run([]) end
    assert error.message == "Usage: mix ehos.mcp.memory <image>"
  end
end
