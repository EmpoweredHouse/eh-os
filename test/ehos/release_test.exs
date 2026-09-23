defmodule Ehos.ReleaseTest do
  # Changes the node's role, which the whole suite reads.
  use ExUnit.Case, async: false

  alias Ehos.Release

  @moduletag evidence: "D-26"

  setup do
    role = Application.fetch_env!(:ehos, :role)
    Application.put_env(:ehos, :role, :operator)
    on_exit(fn -> Application.put_env(:ehos, :role, role) end)
  end

  test "migrations refuse to run outside the governance role" do
    assert_raise RuntimeError, ~r/runs as operator; set EHOS_ROLE=governance/, fn ->
      Release.migrate()
    end
  end

  test "rollbacks refuse to run outside the governance role" do
    assert_raise RuntimeError, ~r/governance role/, fn ->
      Release.rollback(Ehos.Repo, 0)
    end
  end
end
