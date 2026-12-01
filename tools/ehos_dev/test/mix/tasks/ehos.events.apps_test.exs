defmodule Mix.Tasks.Ehos.Events.AppsTest do
  # What the builds do is covered by Ehos.Dev.EventsAppsTest, and a download by
  # Ehos.Dev.EhosctlTest; here, what the task asks of Docker before them, and what it says.
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.CommandRunnerMock
  alias Mix.Tasks.Ehos.Events.Apps

  @moduletag :tmp_dir

  setup :verify_on_exit!

  test "refuses a Docker whose machine ehosctl is not released for", %{tmp_dir: dir} do
    expect(CommandRunnerMock, :run, fn "docker", ["info", "--format", "{{.Architecture}}"] ->
      {"riscv64\n", 0}
    end)

    error = assert_raise Mix.Error, fn -> Apps.run([dir], runner: CommandRunnerMock) end
    assert error.message == "ehosctl is not released for Linux on riscv64"
  end

  test "says when Docker is missing or does not answer", %{tmp_dir: dir} do
    expect(CommandRunnerMock, :run, fn "docker", _args -> {:error, :not_found} end)

    error = assert_raise Mix.Error, fn -> Apps.run([dir], runner: CommandRunnerMock) end
    assert error.message == "`docker` is not installed"

    expect(CommandRunnerMock, :run, fn "docker", _args -> {"no daemon\n", 1} end)

    error = assert_raise Mix.Error, fn -> Apps.run([dir], runner: CommandRunnerMock) end
    assert error.message == "docker info failed with exit status 1:\nno daemon\n"
  end

  test "says how it is run" do
    error = assert_raise Mix.Error, fn -> Apps.run([]) end
    assert error.message == "Usage: mix ehos.events.apps <directory>"
  end
end
