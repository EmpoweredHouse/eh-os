defmodule Ehos.HealthTest do
  use Ehos.DataCase, async: true
  use Hammox.Protect, module: Ehos.HealthImpl, behaviour: Ehos.Health

  alias Ehos.HealthImpl

  test "the governance plane is ready when its database answers" do
    assert ready() == :ok
  end

  # The pool logs the connection it drops when the query times out.
  @tag :capture_log
  test "a database slower than the timeout makes it not ready, with the reason" do
    assert {:error, "database: " <> _reason} = HealthImpl.check("SELECT pg_sleep(1)", 50)
  end

  # The limit must cover the wait for a connection, not only the query: when the pool has no free
  # connection (database restarting, every connection busy), a check that waited in the queue
  # would outlast the kubelet's probe and fail without a reason. The sandbox has its own pool, so
  # this runs against the pool production uses, with one connection kept busy.
  @tag :capture_log
  test "gives up in time while waiting for a busy connection, with the reason" do
    {:ok, pool} =
      Ehos.Repo.start_link(name: nil, pool: DBConnection.ConnectionPool, pool_size: 1)

    test_pid = self()

    # Inside a transaction the connection is checked out before :busy is sent.
    busy =
      Task.async(fn ->
        Ehos.Repo.put_dynamic_repo(pool)

        Ehos.Repo.transaction(fn ->
          send(test_pid, :busy)
          Process.sleep(2_000)
        end)
      end)

    assert_receive :busy, 5_000
    Ehos.Repo.put_dynamic_repo(pool)

    {elapsed, result} = :timer.tc(fn -> HealthImpl.check("SELECT 1", 200) end, :millisecond)

    assert {:error, "database: " <> _reason} = result
    assert elapsed < 600
    Task.await(busy, 5_000)
  end
end
