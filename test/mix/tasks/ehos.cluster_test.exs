defmodule Mix.Tasks.Ehos.ClusterTest do
  # Replaces the Mix shell, so it must not run concurrently with other tests that do.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Ehos.Cluster

  test "names the commands it accepts when given none, several or an unknown one" do
    for args <- [[], ["up", "down"], ["start"]] do
      error = assert_raise Mix.Error, fn -> Cluster.run(args) end
      assert error.message == "Usage: mix ehos.cluster up | deploy | status | down | ledger"
    end
  end
end
