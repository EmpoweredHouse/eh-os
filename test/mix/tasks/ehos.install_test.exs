defmodule Mix.Tasks.Ehos.InstallTest do
  # Replaces the Mix shell, so it must not run beside tests that read it. Every case stops before
  # a program runs; what the installation does is covered by ehos_platform's
  # EhosPlatform.InstallTest (D-92).
  use ExUnit.Case, async: false

  alias Mix.Tasks.Ehos.Install

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "says which digest it needs" do
    error = assert_raise Mix.Error, fn -> Install.run(~w(--name trial)) end
    assert error.message =~ "--digest"

    error =
      assert_raise Mix.Error, fn -> Install.run(~w(--digest latest --host ehos.example.org)) end

    assert error.message =~ "sha256:"
  end

  test "says how to use it" do
    error = assert_raise Mix.Error, fn -> Install.run(~w(now)) end
    assert error.message =~ "Usage: mix ehos.install"
  end
end
