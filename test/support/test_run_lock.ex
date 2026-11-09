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
      "Another test run (#{holder(conn)}) uses the database #{database}. " <>
        "This run waits until it ends. To run beside it, set MIX_TEST_PARTITION."
    )

    %Postgrex.Result{} =
      Postgrex.query!(conn, "SELECT pg_advisory_lock(hashtextextended($1, 0))", [@key],
        timeout: :infinity
      )

    :ok
  end

  # The other runs' connections that take this lock, by the name each gives its connection.
  defp holder(conn) do
    %{rows: rows} =
      Postgrex.query!(
        conn,
        "SELECT application_name, to_char(backend_start AT TIME ZONE 'UTC', 'HH24:MI:SS') FROM pg_stat_activity " <>
          "WHERE datname = current_database() AND starts_with(application_name, $1) " <>
          "AND pid <> pg_backend_pid()",
        [@name]
      )

    Enum.map_join(rows, ", ", fn [name, started] -> "#{name}, started at #{started} UTC" end)
  end
end
