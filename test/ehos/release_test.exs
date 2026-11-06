defmodule Ehos.ReleaseTest do
  use ExUnit.Case, async: true

  alias Ehos.Release

  @moduletag evidence: "D-26"

  test "migrations refuse to run outside the governance role" do
    assert_raise RuntimeError, ~r/runs as operator; set EHOS_ROLE=governance/, fn ->
      refused(:migrate, [:operator])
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
      refused(:invite, ["ada@example.com", :operator])
    end
  end

  test "rollbacks refuse to run outside the governance role" do
    assert_raise RuntimeError, ~r/governance role/, fn ->
      refused(:rollback, [Ehos.Repo, 0, :operator])
    end
  end

  # Called through apply/3: Elixir's type checker sees that each call can only raise, which is what
  # these tests hold.
  defp refused(task, args), do: apply(Release, task, args)
end
