defmodule Ehos.Dev.TmpDirTest do
  use ExUnit.Case, async: true

  alias Ehos.Dev.TmpDir

  test "gives the function an empty directory and returns its result" do
    assert {:ok, dir} = TmpDir.with_tmp_dir("ehos-test", &{:ok, &1})
    assert Path.basename(dir) =~ ~r/^ehos-test-\d+$/
  end

  test "deletes the directory afterwards, also when the function raises" do
    parent = self()

    assert_raise RuntimeError, fn ->
      TmpDir.with_tmp_dir("ehos-test", fn dir ->
        File.write!(Path.join(dir, "file"), "")
        send(parent, {:dir, dir})
        raise "boom"
      end)
    end

    assert_received {:dir, dir}
    refute File.exists?(dir)
  end
end
