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
  as long as the run lives. A second run waits for the first, and says so: a run that must go
  beside another sets `MIX_TEST_PARTITION`, which gives it a database of its own.
  """

  use Boundary, top_level?: true, check: [out: false]

  # #1418, #1423. The text is hashed as the application's own advisory locks are, so no key of
  # theirs can be this one.
  @key "ehos_test_run"

  @doc "Takes the run's lock on the test database, waiting while another run holds it."
  @spec take!() :: :ok
  def take! do
    config = Keyword.take(Ehos.Repo.config(), [:hostname, :port, :database, :username, :password])
    {:ok, conn} = Postgrex.start_link([pool_size: 1] ++ config)

    %{rows: [[taken?]]} =
      Postgrex.query!(conn, "SELECT pg_try_advisory_lock(hashtextextended($1, 0))", [@key])

    if taken?, do: :ok, else: wait(conn, config[:database])
  end

  defp wait(conn, database) do
    IO.puts(
      :stderr,
      "Another test run uses the database #{database}. This run waits until it ends. " <>
        "To run beside it, set MIX_TEST_PARTITION."
    )

    %Postgrex.Result{} =
      Postgrex.query!(conn, "SELECT pg_advisory_lock(hashtextextended($1, 0))", [@key],
        timeout: :infinity
      )

    :ok
  end
end
