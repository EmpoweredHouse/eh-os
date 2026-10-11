defmodule Mix.Tasks.Ehos.Release.FileTest do
  # Replaces the Mix shell, which is global.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Ehos.Release.File, as: ReleaseFile

  @moduletag evidence: "D-91"
  @moduletag :tmp_dir

  @commit String.duplicate("c0ffee12", 5)
  @image "ghcr.io/empoweredhouse/ehos@sha256:" <> String.duplicate("0f", 32)

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "writes what Ehos.Version says, with the commit and the image", %{tmp_dir: dir} do
    output = Path.join(dir, "release.json")

    ReleaseFile.run(["--commit", @commit, "--image", @image, "--output", output])

    assert_received {:mix_shell, :info, ["wrote " <> ^output]}

    assert output |> File.read!() |> Jason.decode!() ==
             Ehos.Version.release(commit: @commit, image: @image)
  end

  test "refuses a run without a commit" do
    assert_raise Mix.Error, ~r/Usage/, fn -> ReleaseFile.run(["--image", @image]) end
  end

  test "refuses a commit that is empty or shortened" do
    for commit <- ["", "c0ffee", String.upcase(@commit)] do
      assert_raise Mix.Error, ~r/full commit/, fn ->
        ReleaseFile.run(["--commit", commit, "--image", @image])
      end
    end
  end

  test "refuses an image named by tag rather than by digest" do
    assert_raise Mix.Error, ~r/by digest/, fn ->
      ReleaseFile.run(["--commit", @commit, "--image", "ghcr.io/empoweredhouse/ehos:main"])
    end
  end
end
