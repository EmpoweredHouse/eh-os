defmodule Mix.Tasks.Ehos.Ehosctl.FetchTest do
  # Replaces the Mix shell and the token the task reads, so it must not run beside tests that read
  # either. What a download checks is covered by Ehos.Dev.EhosctlTest; here, what the task asks
  # for when it has nothing to keep.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Ehos.Ehosctl.Fetch

  @moduletag :tmp_dir

  setup do
    saved = System.get_env("EHOSCTL_RELEASE_TOKEN")
    System.delete_env("EHOSCTL_RELEASE_TOKEN")
    Mix.shell(Mix.Shell.Process)

    on_exit(fn ->
      Mix.shell(Mix.Shell.IO)
      if saved, do: System.put_env("EHOSCTL_RELEASE_TOKEN", saved)
    end)
  end

  test "asks for the token when no binary of the pinned build is there", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "ehosctl"), "not the pinned build")

    error = assert_raise Mix.Error, fn -> Fetch.run(["--dir", dir]) end

    assert error.message =~ "Set EHOSCTL_RELEASE_TOKEN to a GitHub token that reads"
    refute_received {:mix_shell, :info, _path}
  end
end
