defmodule Ehos.OperatorTest do
  use ExUnit.Case, async: true

  @moduletag evidence: "D-26"

  test "the operator tree starts on its own, without the governance plane's processes" do
    pid = start_supervised!({Ehos.Operator, []})

    assert Process.alive?(pid)
    assert Supervisor.which_children(pid) == []
  end

  test "the leader-election lease lives in ehos-system, where the operator's Role applies" do
    # Verified against a k3s cluster: without this, bonny puts the lease in `default`.
    assert Bonny.Config.namespace() == "ehos-system"
    assert Bonny.Config.name() == "ehos-operator"
  end
end
