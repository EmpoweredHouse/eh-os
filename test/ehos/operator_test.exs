defmodule Ehos.OperatorTest do
  use ExUnit.Case, async: true

  @moduletag evidence: "D-26"

  test "the operator tree starts on its own, without the governance plane's processes" do
    pid = start_supervised!({Ehos.Operator, []})

    assert Process.alive?(pid)
    assert Supervisor.which_children(pid) == []
  end
end
