defmodule Ehos.DeploymentIdentities.TrustedTest do
  # D-110, step 2: the trusted repositories in memory on a node, read again when a trust changes
  # anywhere, kept when a read fails, and none while the set has never been read, so a token whose
  # repository nobody trusts never reaches the database.
  use ExUnit.Case, async: true

  alias Ehos.DeploymentIdentities.Trusted

  @moduletag evidence: "D-110"
  @moduletag :capture_log

  setup do
    {:ok, ids} = Agent.start_link(fn -> {:ok, [2002]} end)
    table = :"trusted_#{System.unique_integer([:positive])}"

    read = fn ->
      case Agent.get(ids, & &1) do
        {:ok, ids} -> ids
        :down -> raise DBConnection.ConnectionError, "the database is away"
      end
    end

    %{ids: ids, table: table, read: read}
  end

  defp start(c) do
    pid = start_supervised!({Trusted, name: nil, table: c.table, read: c.read})
    # Its first read is done before it answers anything else.
    _ = :sys.get_state(pid)
    pid
  end

  test "a repository is trusted from memory, and the set is read again when a trust changes", c do
    pid = start(c)

    assert Trusted.trusted?(2002, c.table)
    refute Trusted.trusted?(3003, c.table)

    Agent.update(c.ids, fn _ -> {:ok, [3003]} end)
    :ok = Trusted.changed()
    # The message reaches it before this request does: one process, in order.
    _ = :sys.get_state(pid)

    refute Trusted.trusted?(2002, c.table)
    assert Trusted.trusted?(3003, c.table)
  end

  test "a read that fails keeps the last set, and the process lives", c do
    pid = start(c)
    Agent.update(c.ids, fn _ -> :down end)

    send(pid, :refresh)
    _ = :sys.get_state(pid)

    assert Process.alive?(pid)
    assert Trusted.trusted?(2002, c.table)
  end

  test "while the set has never been read, nothing is trusted", c do
    Agent.update(c.ids, fn _ -> :down end)
    pid = start(c)

    assert Process.alive?(pid)
    refute Trusted.trusted?(2002, c.table)
  end
end
