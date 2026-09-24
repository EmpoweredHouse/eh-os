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

  describe "await/3" do
    test "returns as soon as the database answers" do
      {:ok, calls} = Agent.start_link(fn -> 0 end)

      check = fn ->
        case Agent.get_and_update(calls, &{&1 + 1, &1 + 1}) do
          3 -> :ok
          _earlier -> {:error, "connection refused"}
        end
      end

      assert Release.await(check, 5, 0) == :ok
      assert Agent.get(calls, & &1) == 3
    end

    test "gives up after the last attempt, with the last reason" do
      assert_raise RuntimeError, "gave up waiting: database: connection refused", fn ->
        Release.await(fn -> {:error, "database: connection refused"} end, 3, 0)
      end
    end
  end

  test "invitations refuse to run outside the governance role" do
    assert_raise RuntimeError, ~r/governance role/, fn ->
      Release.invite("ada@example.com")
    end
  end

  test "rollbacks refuse to run outside the governance role" do
    assert_raise RuntimeError, ~r/governance role/, fn ->
      Release.rollback(Ehos.Repo, 0)
    end
  end
end
