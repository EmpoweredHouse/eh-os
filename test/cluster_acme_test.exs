defmodule Ehos.ClusterAcmeTest do
  # Ehos.ClusterAcme's own logic, which needs no cluster: the cluster tests are excluded by default.
  use ExUnit.Case, async: true

  alias Ehos.ClusterAcme

  describe "whether a run gives a restore its time (#1447)" do
    test "gives it with a timeout of the restore's bound or more, or none" do
      for timeout <- [ClusterAcme.restore_timeout(), ClusterAcme.restore_timeout() + 1, :infinity] do
        assert ClusterAcme.restore_time?(timeout: timeout, trace: false), inspect(timeout)
      end
    end

    test "gives it under --trace, which runs every callback with no bound" do
      assert ClusterAcme.restore_time?(timeout: 60_000, trace: true)
    end

    test "does not give it with ExUnit's default timeout" do
      refute ClusterAcme.restore_time?(timeout: 60_000, trace: false)
    end
  end
end
