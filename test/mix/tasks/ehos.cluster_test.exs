defmodule Mix.Tasks.Ehos.ClusterTest do
  # Replaces the Mix shell, so it must not run concurrently with other tests that do.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Ehos.Cluster

  test "names the commands it accepts when given none, several or an unknown one" do
    # --from-release is up's alone, --yes down's alone.
    for args <- [
          [],
          ["up", "down"],
          ["start"],
          ["deploy", "--from-release", "newest"],
          ["down", "--from-release", "newest"],
          ["up", "--yes"],
          ["status", "--yes"]
        ] do
      error = assert_raise Mix.Error, fn -> Cluster.run(args) end

      assert error.message ==
               "Usage: mix ehos.cluster up [--from-release newest|VERSION] | deploy | status | " <>
                 "down [--yes] | ledger"
    end

    assert_raise OptionParser.ParseError, fn -> Cluster.run(["up", "--from"]) end
  end
end
