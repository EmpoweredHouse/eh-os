defmodule Mix.Tasks.Ehos.Chart.PublicSuffixesTest do
  # Replaces the Mix shell, so it must not run beside tests that read it. What a download does is
  # covered by Ehos.Dev.PublicSuffixesTest; here, the task with a list already downloaded.
  use ExUnit.Case, async: false

  alias Ehos.Dev.PublicSuffixes
  alias Mix.Tasks.Ehos.Chart.PublicSuffixes, as: Task

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
    File.mkdir_p!(Path.join(dir, Path.dirname(PublicSuffixes.file_path())))
    :ok
  end

  test "writes the chart's copy from a list already downloaded, and says where", %{tmp_dir: dir} do
    from = Path.join(dir, "list.dat")
    File.write!(from, "// ICANN\nco.uk\n")

    Task.run(["--from", from, "--root", dir])

    path = Path.join(dir, PublicSuffixes.file_path())
    assert File.read!(path) == PublicSuffixes.file("co.uk\n", Date.utc_today())
    assert_received {:mix_shell, :info, ["Wrote " <> _path]}
  end

  test "stops on a list it cannot read", %{tmp_dir: dir} do
    from = Path.join(dir, "missing.dat")

    error = assert_raise Mix.Error, fn -> Task.run(["--from", from, "--root", dir]) end

    assert error.message == "#{from} could not be read: no such file or directory"
  end
end
