defmodule Ehos.TestRunLock do
  @moduledoc """
  One test run at a time on a test database.

  Two runs of `mix test` on one database, such as `mix precommit` beside a run of one file in the
  same checkout, break each other's tests:

  - fixtures name what they make with `System.unique_integer/1`, which is unique within one BEAM
    only, so both runs insert the same emails and names, and wait on each other's rows until
    PostgreSQL ends one with a deadlock;
  - a migration test migrates down and up inside its transaction, and its locks on every table
    deadlock with the other run's tests.

  `take!/0`, from `test/test_helper.exs` before any test, takes a session lock on the database for
  as long as the run and its connection live. A second run waits for the first, and names its
  operating system process: a run that must go beside another, such as a run of the cluster tests,
  sets `MIX_TEST_PARTITION`, which gives it a database of its own.

  The lock does not cover what the `mix test` alias does before `test/test_helper.exs`: a second
  run migrates the database first, which changes nothing when both runs have the same migrations.
  If PostgreSQL ends the lock's connection during a run, the lock is gone until the run ends.
  """

  use Boundary, top_level?: true, check: [out: false]

  # #1418, #1423. A text that no advisory lock of the application hashes, so a test of the run never
  # waits on it.
  @key "ehos_test_run"

  # The connection's name in pg_stat_activity, by which a waiting run finds the one it waits for.
  @name "ehos test run"

  @doc "Takes the run's lock on the test database, waiting while another run holds it."
  @spec take!() :: :ok
  def take! do
    config = Keyword.take(Ehos.Repo.config(), [:hostname, :port, :database, :username, :password])
    name = "#{@name} #{System.pid()}"

    {:ok, conn} =
      Postgrex.start_link([pool_size: 1, parameters: [application_name: name]] ++ config)

    %{rows: [[taken?]]} =
      Postgrex.query!(conn, "SELECT pg_try_advisory_lock(hashtextextended($1, 0))", [@key])

    if taken?, do: :ok, else: wait(conn, config[:database])
  end

  defp wait(conn, database) do
    IO.puts(
      :stderr,
      "Another test run#{holder(conn)} uses the database #{database}. " <>
        "This run waits until it ends. To run beside it, set MIX_TEST_PARTITION."
    )

    %Postgrex.Result{} =
      Postgrex.query!(conn, "SELECT pg_advisory_lock(hashtextextended($1, 0))", [@key],
        timeout: :infinity
      )

    :ok
  end

  # The connection that holds the lock, not another that waits for it, by the name each run gives
  # its connection; nothing when it has ended meanwhile.
  @holder """
  SELECT a.application_name, a.pid,
         to_char(a.backend_start AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS')
  FROM pg_locks l JOIN pg_stat_activity a ON a.pid = l.pid
  WHERE l.locktype = 'advisory' AND l.granted AND l.objsubid = 1
    AND l.database = (SELECT oid FROM pg_database WHERE datname = current_database())
    AND ((l.classid::bigint << 32) | l.objid::bigint) = hashtextextended($1, 0)
  """

  defp holder(conn) do
    case Postgrex.query!(conn, @holder, [@key]).rows do
      [[name, pid, started] | _] -> " (#{named(name, pid)}, started #{started} UTC)"
      [] -> ""
    end
  end

  # A run of a checkout older than this module gives its connection no name.
  defp named("", pid), do: "PostgreSQL connection #{pid}"
  defp named(name, _pid), do: name
end
