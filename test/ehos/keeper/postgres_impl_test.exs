defmodule Ehos.Keeper.PostgresImplTest do
  # D-171: the keeper's sweep, run against the test's own PostgreSQL, as a role made for the
  # module the way ehos_keeper is on an instance: no superuser, a member of pg_signal_backend
  # alone, so PostgreSQL hides from it what it hides from ehos_keeper in pg_stat_activity. Roles
  # are the server's, not the database's, so each test names its own, and the module is not async.
  #
  # The keeper's TLS and its certificate are the cluster test's (test/cluster/keeper_test.exs).
  use ExUnit.Case, async: false

  alias Ehos.Keeper.PostgresImpl

  @moduletag evidence: "D-171"
  # A connection the sweep ends logs that it could not sign in again.
  @moduletag :capture_log

  # Its own name each run: roles are shared by every run against the server.
  setup_all do
    name = "ehos_keeper_test_" <> random()
    sql!(~s|CREATE ROLE "#{name}" LOGIN PASSWORD 'keeper-test' IN ROLE pg_signal_backend|)
    on_exit(fn -> sql!(~s|DROP ROLE IF EXISTS "#{name}"|) end)
    %{keeper_role: name}
  end

  setup %{keeper_role: name} do
    keeper =
      start_supervised!(
        {Postgrex, Keyword.merge(connection(), username: name, password: "keeper-test")},
        id: :keeper
      )

    %{keeper: keeper}
  end

  test "ends the backends of a session's role past its end or without its sign-in, and no other",
       %{keeper: keeper} do
    [expired, ended, live] = for _n <- 1..3, do: role!()
    [expired_conn, ended_conn, live_conn] = Enum.map([expired, ended, live], &sign_in!/1)

    # As CloudNativePG applies a session's end, once each has signed in.
    sql!(~s|ALTER ROLE "#{expired}" VALID UNTIL '2000-01-01'|)
    sql!(~s|ALTER ROLE "#{ended}" NOLOGIN|)

    {:ok, swept} = PostgresImpl.sweep(keeper, 3_000)

    # The server's other backends are another run's to keep: only this test's roles count.
    assert Enum.sort(for %{role: role} <- swept.ended, role in [expired, ended, live], do: role) ==
             Enum.sort([expired, ended])

    assert gone?(expired_conn)
    assert gone?(ended_conn)
    assert {:ok, _result} = Postgrex.query(live_conn, "SELECT 1", [])
  end

  test "ends the backend of a role that is gone", %{keeper: keeper} do
    name = role!()
    conn = sign_in!(name)
    pid = backend_pid(conn)
    sql!(~s|DROP ROLE "#{name}"|)

    {:ok, swept} = PostgresImpl.sweep(keeper, 3_000)

    assert %{pid: pid, role: nil} in swept.ended
    assert gone?(conn)
  end

  defp role! do
    name = "ehos_s_" <> random()
    sql!(~s|CREATE ROLE "#{name}" LOGIN PASSWORD 'keeper-test' VALID UNTIL 'infinity'|)
    on_exit(fn -> sql!(~s|DROP ROLE IF EXISTS "#{name}"|) end)
    name
  end

  # Its own connection, as the role, which the sweep may end: its exits are not the test's.
  defp sign_in!(role) do
    {:ok, conn} =
      connection()
      |> Keyword.merge(username: role, password: "keeper-test", backoff_type: :stop)
      |> Postgrex.start_link()

    Process.unlink(conn)
    # Before its role is dropped, so it never tries to sign in again after the test.
    on_exit(fn -> Process.exit(conn, :kill) end)
    {:ok, _result} = Postgrex.query(conn, "SELECT 1", [])
    conn
  end

  # Ended: the query fails, or the connection, which does not sign in again, has stopped.
  defp gone?(conn) do
    match?({:error, _error}, Postgrex.query(conn, "SELECT 1", []))
  catch
    :exit, _reason -> true
  end

  defp backend_pid(conn) do
    {:ok, %{rows: [[pid]]}} = Postgrex.query(conn, "SELECT pg_backend_pid()", [])
    pid
  end

  # On a connection of its own, which an on_exit callback may open too.
  defp sql!(statement) do
    {:ok, conn} = Postgrex.start_link(connection())
    Postgrex.query!(conn, statement, [])
    GenServer.stop(conn)
  end

  defp connection do
    :ehos
    |> Application.fetch_env!(Ehos.Repo)
    |> Keyword.take([:username, :password, :hostname, :port, :database])
    |> Keyword.put(:pool_size, 1)
  end

  defp random,
    do:
      :crypto.strong_rand_bytes(13)
      |> Base.encode32(case: :lower, padding: false)
      |> binary_part(0, 20)
end
