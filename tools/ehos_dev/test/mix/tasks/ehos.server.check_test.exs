defmodule Mix.Tasks.Ehos.Server.CheckTest do
  # Replaces the Mix shell and the tokens the task reads, so it must not run beside tests that read
  # either. What each step does is covered by Ehos.Dev.ServerCheckTest; here, what the task refuses
  # before it downloads `ehosctl` or asks GitHub, and `down` after a run that made nothing.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Ehos.Server.Check

  @variables ~w(EHOSCTL_RELEASE_TOKEN GITHUB_TOKEN OCI_USER_OCID)

  setup do
    saved = Map.new(@variables, &{&1, System.get_env(&1)})
    Enum.each(@variables, &System.delete_env/1)
    Mix.shell(Mix.Shell.Process)

    on_exit(fn ->
      Mix.shell(Mix.Shell.IO)
      for {name, value} <- saved, value, do: System.put_env(name, value)
    end)
  end

  test "down removes nothing, and needs no token, when no server was made" do
    Check.run(~w(down --name nothing-made))

    assert_received {:mix_shell, :info, [message]}
    assert message =~ "No server ehos-nothing-made was made"
  end

  test "asks for the token eh-os's releases are read with before anything is downloaded or made" do
    error =
      assert_raise Mix.Error, fn ->
        Check.run(~w(--version 0.18.0 --provider oci --name nothing-made))
      end

    assert error.message =~ "Set GITHUB_TOKEN to a token that reads EmpoweredHouse/eh-os"
    refute_received {:mix_shell, :info, _summary}
  end

  # #927's review: the pinned ehosctl's Traefik serves no EHOS before 0.17.0 (#846), and a server
  # made for one would be wasted.
  test "refuses a release before 0.17.0 before anything is downloaded, read or made" do
    # One of Oracle's variables alone would be refused when Oracle's key is written, which comes
    # after (#927's review).
    System.put_env("OCI_USER_OCID", "ocid1.user.oc1..example")

    error =
      assert_raise Mix.Error, fn ->
        Check.run(~w(--version 0.16.0 --provider oci --upgrade-to 0.18.0 --name nothing-made))
      end

    assert error.message =~ "Install 0.17.0 or later"
    refute error.message =~ "GITHUB_TOKEN"
    refute_received {:mix_shell, :info, _summary}
  end

  # D-95: the check installs a release by version, never a build by digest.
  test "refuses a digest when it reads its options, the first thing it does" do
    digest = "sha256:" <> String.duplicate("0", 64)

    assert_raise OptionParser.ParseError, ~r/--digest/, fn ->
      Check.run(~w(--digest #{digest} --name nothing-made))
    end

    refute_received {:mix_shell, _level, _message}
  end

  test "says how to use it" do
    # A run names its cloud: `ehosctl server up` chooses none (ehos-tools#343).
    for args <- [
          [],
          ~w(restart --version 0.6.0 --provider oci),
          ~w(up down),
          ~w(--upgrade-to 0.6.0),
          ~w(--version 0.6.0 --name nothing-made),
          ~w(--version 0.6.0 --provider oracle --name nothing-made),
          ["--version", "0.6.0", "--provider", "", "--name", "nothing-made"]
        ] do
      error = assert_raise Mix.Error, fn -> Check.run(args) end
      assert error.message =~ "Usage: mix ehos.server.check --version V --provider oci|aws|gcp"
    end
  end
end
