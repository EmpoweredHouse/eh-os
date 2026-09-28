defmodule Ehos.Unboxed do
  @moduledoc """
  For tests whose transactions have to see each other: they run outside the sandbox and commit,
  and remove their rows afterwards. Committed rows are visible to other tests, so a test that uses
  this is `async: false`.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import ExUnit.Assertions, only: [flunk: 1, assert: 1, assert_receive: 2]

  alias Ecto.Adapters.SQL.Sandbox
  alias Ehos.Repo

  @doc "Runs `fun` on a connection of its own, outside the sandbox."
  def run(fun), do: Sandbox.unboxed_run(Repo, fun)

  @doc """
  Waits until `call` is shown waiting on a lock, not merely slow: PostgreSQL lists its ungranted
  request. Fails if `call` finishes first, or never waits.

  `locktype` is `"advisory"` for an advisory lock, or `"transactionid"` for a row another
  transaction has locked, which PostgreSQL lists as a wait for that transaction. Only waits of
  connections to this database count: other worktrees' tests can share the server.
  """
  def await_waiting_on_lock(call, locktype \\ "advisory", attempts \\ 50)

  def await_waiting_on_lock(_call, _locktype, 0),
    do: flunk("the second call never waited for the lock")

  def await_waiting_on_lock(call, locktype, attempts) do
    if result = Task.yield(call, 0), do: flunk("the second call did not wait: #{inspect(result)}")

    %{rows: [[waiting]]} =
      run(fn ->
        Repo.query!(
          """
          SELECT count(*) FROM pg_locks l JOIN pg_stat_activity a ON a.pid = l.pid
          WHERE l.locktype = $1 AND NOT l.granted AND a.datname = current_database()
          """,
          [locktype]
        )
      end)

    if waiting == 0 do
      Process.sleep(100)
      await_waiting_on_lock(call, locktype, attempts - 1)
    end
  end

  @doc """
  Runs `fun` in a transaction outside the sandbox that stays open until `commit/1`, and returns
  its task once `fun` has run.
  """
  def hold(fun) do
    test = self()
    holder = Task.async(fn -> run(fn -> held(fun, test) end) end)
    assert_receive :holding, 5_000
    holder
  end

  @doc "Commits a transaction `hold/1` holds open."
  def commit(holder) do
    send(holder.pid, :commit)
    assert {:ok, :committed} = Task.await(holder)
  end

  defp held(fun, test), do: Repo.transact(fn -> open(fun, test) end)

  defp open(fun, test) do
    fun.()
    send(test, :holding)

    receive do
      :commit -> {:ok, :committed}
    end
  end

  @doc "Removes the people with these ids, with their principals, bindings, tokens and rows."
  def remove_people(ids) do
    ids = Enum.map(ids, &Ecto.UUID.dump!/1)

    run(fn ->
      # The audit record refuses deletion (D-39). The tests connect as a superuser, who can turn
      # triggers off for one transaction: nothing the governance plane's own role could do.
      {:ok, :removed} =
        Repo.transact(fn ->
          _ = Repo.query!("SET LOCAL session_replication_role = replica")

          _ =
            Repo.query!(
              "DELETE FROM audit_events WHERE actor_id = ANY($1) OR subject_id = ANY($1)",
              [ids]
            )

          {:ok, :removed}
        end)

      for statement <- [
            "DELETE FROM role_bindings WHERE principal_id = ANY($1)",
            "DELETE FROM people_tokens WHERE person_id = ANY($1)",
            "DELETE FROM people WHERE id = ANY($1)",
            "DELETE FROM principals WHERE id = ANY($1)"
          ],
          do: Repo.query!(statement, [ids])
    end)

    :ok
  end
end
