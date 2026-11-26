defmodule Mix.Tasks.Ehos.Ehosctl.FetchTest do
  # Replaces the Mix shell, so it must not run beside tests that read it. GitHub is Req.Test's.
  # What a download checks is covered by Ehos.Dev.EhosctlTest; here, what the task says.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Ehos.Ehosctl.Fetch

  @moduletag :tmp_dir

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "says what GitHub answered when the download fails, and prints no path", %{tmp_dir: dir} do
    Req.Test.stub(__MODULE__, &Plug.Conn.send_resp(&1, 404, ""))

    error =
      assert_raise Mix.Error, fn ->
        Fetch.run(["--dir", dir], plug: {Req.Test, __MODULE__})
      end

    assert error.message =~ "has no SHA256SUMS to download"
    refute_received {:mix_shell, :info, _path}
  end
end
