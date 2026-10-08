defmodule Mix.Tasks.Ehos.Server.CheckTest do
  # Replaces the Mix shell and EHOS_STATE_PASSPHRASE, so it must not run beside tests that read
  # either. Without the passphrase the run stops at its first step, before any program runs; what
  # each step does is covered by Ehos.Dev.ServerCheckTest.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Ehos.Server.Check

  @moduletag :tmp_dir

  @digest "sha256:" <> String.duplicate("ab", 32)

  setup do
    passphrase = System.get_env("EHOS_STATE_PASSPHRASE")
    System.delete_env("EHOS_STATE_PASSPHRASE")
    Mix.shell(Mix.Shell.Process)

    on_exit(fn ->
      Mix.shell(Mix.Shell.IO)
      if passphrase, do: System.put_env("EHOS_STATE_PASSPHRASE", passphrase)
    end)
  end

  test "reports the run, appends its summary to the file given, and fails with the step that failed",
       %{tmp_dir: tmp_dir} do
    key = Path.join(tmp_dir, "id_ed25519")
    File.write!(key, "private")
    # Not `.md`: the test's directory stays under tmp/, where `mix check` lints Markdown.
    summary = Path.join(tmp_dir, "summary.txt")
    File.write!(summary, "# Before\n")

    error =
      assert_raise Mix.Error, fn ->
        Check.run(
          ~w(--digest #{@digest} --name nothing-made --ssh-key #{key} --summary #{summary})
        )
      end

    assert error.message =~ "Server made from nothing (`mix ehos.server up`) failed"
    assert error.message =~ "EHOS_STATE_PASSPHRASE"

    written = File.read!(summary)
    assert written =~ "# Before\n## A server from nothing"
    assert written =~ "The application never served"
    assert_received {:mix_shell, :info, ["## A server from nothing" <> _]}
  end

  test "down removes nothing, and succeeds, when no server was made" do
    Check.run(~w(down --name nothing-made))

    assert_received {:mix_shell, :info, [message]}
    assert message =~ "No server ehos-nothing-made was made"
  end

  test "refuses a digest that is not one before anything is made" do
    error = assert_raise Mix.Error, fn -> Check.run(~w(--digest latest --name nothing-made)) end
    assert error.message =~ "--digest must be sha256:"
    refute_received {:mix_shell, :info, _summary}
  end

  test "says how to use it" do
    for args <- [[], ~w(restart --digest #{@digest}), ~w(up down)] do
      error = assert_raise Mix.Error, fn -> Check.run(args) end
      assert error.message =~ "Usage: mix ehos.server.check"
    end
  end
end
