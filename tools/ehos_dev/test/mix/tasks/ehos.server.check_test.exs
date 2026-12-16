defmodule Mix.Tasks.Ehos.Server.CheckTest do
  # Replaces the Mix shell, so it must not run beside tests that read it. The variables the task
  # reads come from Ehos.Dev.EnvironmentMock, which expects each read, so a test that expects none
  # holds that the task reads none. What each step does is covered by Ehos.Dev.ServerCheckTest;
  # here, what the task refuses before it downloads `ehosctl` or asks GitHub, and `down` after a
  # run that made nothing.
  use ExUnit.Case, async: false

  import Hammox

  alias Ehos.Dev.EnvironmentMock
  alias Mix.Tasks.Ehos.Server.Check

  @oci_variables ~w(OCI_TENANCY_OCID OCI_USER_OCID OCI_FINGERPRINT OCI_REGION OCI_PRIVATE_KEY)

  setup :verify_on_exit!

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "down removes nothing, and needs no token, when no server was made" do
    run(~w(down --name nothing-made))

    assert_received {:mix_shell, :info, [message]}
    assert message =~ "No server ehos-nothing-made was made"
  end

  test "asks for the token eh-os's releases are read with before anything is downloaded or made" do
    # Oracle's credentials are read first; with none set, the configuration a person keeps is used.
    mock_get(@oci_variables ++ ["GITHUB_TOKEN"], %{})

    error =
      assert_raise Mix.Error, fn ->
        run(~w(--version 0.18.0 --provider oci --name nothing-made))
      end

    assert error.message =~ "Set GITHUB_TOKEN to a token that reads EmpoweredHouse/eh-os"
    refute_received {:mix_shell, :info, _summary}
  end

  # #927's review: the pinned ehosctl's Traefik serves no EHOS before 0.17.0 (#846), and a server
  # made for one would be wasted.
  test "refuses a release before 0.17.0 before anything is downloaded, read or made" do
    # Oracle's credentials, which come after, are not read: the mock expects no read. One of them
    # alone would be refused when Oracle's key is written (#927's review).
    error =
      assert_raise Mix.Error, fn ->
        run(~w(--version 0.16.0 --provider oci --upgrade-to 0.18.0 --name nothing-made))
      end

    assert error.message =~ "Install 0.17.0 or later"
    refute error.message =~ "GITHUB_TOKEN"
    refute_received {:mix_shell, :info, _summary}
  end

  # D-95: the check installs a release by version, never a build by digest.
  test "refuses a digest when it reads its options, the first thing it does" do
    digest = "sha256:" <> String.duplicate("0", 64)

    assert_raise OptionParser.ParseError, ~r/--digest/, fn ->
      run(~w(--digest #{digest} --name nothing-made))
    end

    refute_received {:mix_shell, _level, _message}
  end

  test "raises with what a failed program printed, after the sentence that says it failed" do
    failure = %EhosPlatform.Failure{
      said: "`helm` failed with exit status 1.",
      tool_output: [{"helm", "Error: boom\n"}]
    }

    error = assert_raise Mix.Error, fn -> Check.outcome({:error, failure}) end
    assert error.message == "`helm` failed with exit status 1.\nError: boom\n"
  end

  test "in a GitHub Actions job, masks what it is given in the log; elsewhere, masks nothing" do
    assert Check.mask("true").("held-bytes") == :ok
    assert_received {:mix_shell, :info, ["::add-mask::held-bytes"]}

    assert Check.mask(nil) == nil
    assert Check.mask("false") == nil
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
      error = assert_raise Mix.Error, fn -> run(args) end
      assert error.message =~ "Usage: mix ehos.server.check --version V --provider oci|aws|gcp"
    end
  end

  defp run(args), do: Check.run(args, environment: EnvironmentMock)

  # Each of `names` read once, in that order, answering what `variables` holds.
  defp mock_get(names, variables) do
    for name <- names do
      expect(EnvironmentMock, :get, fn ^name -> variables[name] end)
    end
  end
end
