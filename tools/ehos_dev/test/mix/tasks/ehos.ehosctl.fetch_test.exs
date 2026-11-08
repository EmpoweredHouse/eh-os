defmodule Mix.Tasks.Ehos.Ehosctl.FetchTest do
  # Replaces the Mix shell, so it must not run beside tests that read it. The token comes from
  # Ehos.Dev.EnvironmentMock. What a download checks is covered by Ehos.Dev.EhosctlTest; here,
  # what the task asks for when it has nothing to keep.
  use ExUnit.Case, async: false

  import Hammox

  alias Ehos.Dev.EnvironmentMock
  alias Mix.Tasks.Ehos.Ehosctl.Fetch

  @moduletag :tmp_dir

  setup :verify_on_exit!

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "asks for the token when no binary of the pinned build is there", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "ehosctl"), "not the pinned build")
    mock_get(%{})

    error =
      assert_raise Mix.Error, fn ->
        Fetch.run(["--dir", dir], environment: EnvironmentMock)
      end

    assert error.message =~ "Set EHOSCTL_RELEASE_TOKEN to a GitHub token that reads"
    refute_received {:mix_shell, :info, _path}
  end

  defp mock_get(variables) do
    expect(EnvironmentMock, :get, fn "EHOSCTL_RELEASE_TOKEN" = name -> variables[name] end)
  end
end
