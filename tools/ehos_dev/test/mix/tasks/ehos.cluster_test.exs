defmodule Mix.Tasks.Ehos.ClusterTest do
  # Replaces the Mix shell, so it must not run concurrently with other tests that do.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Ehos.Cluster

  test "names the commands it accepts when given none, several or an unknown one" do
    # --from-release and --k3s are up's alone, --yes down's alone.
    for args <- [
          [],
          ["up", "down"],
          ["restart"],
          ["start", "--yes"],
          ["deploy", "--from-release", "newest"],
          ["down", "--from-release", "newest"],
          ["deploy", "--k3s", "v1.36.4-k3s1"],
          ["start", "--k3s", "v1.36.4-k3s1"],
          ["up", "--k3s", "latest"],
          ["up", "--k3s", "v1.36.4+k3s1"],
          # The form of a tag, but no version: Elixir's Version refuses a leading zero.
          ["up", "--k3s", "v01.37.1-k3s1"],
          ["up", "--yes"],
          ["status", "--yes"]
        ] do
      # Through command/2, which runs nothing, so a word that becomes a command starts nothing.
      {options, args} = OptionParser.parse!(args, strict: Cluster.switches())
      error = assert_raise Mix.Error, fn -> Cluster.command(args, options) end

      assert error.message ==
               "Usage: mix ehos.cluster up [--from-release newest|VERSION] [--k3s vX.Y.Z-k3sN] | " <>
                 "deploy | status | start | down [--yes] | ledger | outside-database"
    end

    # D-268: CI's shard of the oldest Kubernetes makes its cluster on the k3s it names.
    {options, args} =
      OptionParser.parse!(["up", "--from-release", "newest", "--k3s", "v1.36.4-k3s1"],
        strict: Cluster.switches()
      )

    assert Cluster.command(args, options) ==
             {{Ehos.Dev.Cluster, :up}, [from_release: "newest", k3s: "v1.36.4-k3s1"]}

    assert_raise OptionParser.ParseError, fn -> Cluster.run(["up", "--from"]) end
  end

  test "raises with what a failed program printed, after the sentence that says it failed" do
    failure = %EhosPlatform.Failure{
      said: "`helm` failed with exit status 1.",
      tool_output: [{"helm", "Error: boom\n"}]
    }

    error = assert_raise Mix.Error, fn -> Cluster.outcome({:error, failure}) end
    assert error.message == "`helm` failed with exit status 1.\nError: boom\n"
  end

  describe "down" do
    setup do
      Mix.shell(Mix.Shell.Process)
      on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
    end

    test "asks before deleting, and keeps the cluster unless the answer is yes" do
      for args <- [[], ["--no-yes"]], answer <- [true, false] do
        {{Ehos.Dev.Cluster, :down}, [confirm: confirm]} =
          Cluster.command(["down"], OptionParser.parse!(args, strict: [yes: :boolean]) |> elem(0))

        send(self(), {:mix_shell_input, :yes?, answer})
        assert confirm.("This deletes the cluster ehos.") == answer
        assert_received {:mix_shell, :yes?, ["This deletes the cluster ehos. Delete it?"]}
      end
    end

    test "keeps the cluster on Enter, or with nothing to read from" do
      Mix.shell(Mix.Shell.IO)
      {_command, [confirm: confirm]} = Cluster.command(["down"], [])

      for input <- ["\n", ""] do
        ExUnit.CaptureIO.capture_io(input, fn ->
          refute confirm.("This deletes the cluster ehos.")
        end)
      end
    end

    test "deletes without asking with --yes" do
      assert {{Ehos.Dev.Cluster, :down}, [confirm: confirm]} =
               Cluster.command(["down"], yes: true)

      assert confirm.("This deletes the cluster ehos.")
      refute_received {:mix_shell, :yes?, _message}
    end
  end
end
