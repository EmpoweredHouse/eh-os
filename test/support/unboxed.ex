defmodule Ehos.Unboxed do
  @moduledoc """
  For tests whose transactions have to see each other: they run outside the sandbox and commit,
  and remove their rows afterwards. Committed rows are visible to other tests, so a test that uses
  this is `async: false`.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import ExUnit.Assertions, only: [flunk: 1]

  alias Ecto.Adapters.SQL.Sandbox
  alias Ehos.Repo

  @doc "Runs `fun` on a connection of its own, outside the sandbox."
  def run(fun), do: Sandbox.unboxed_run(Repo, fun)

  @doc """
  Waits until `call` is shown waiting on an advisory lock, not merely slow: PostgreSQL lists its
  ungranted request in this database. Fails if `call` finishes first, or never waits.
  """
  def await_waiting_on_lock(call, attempts \\ 50)

  def await_waiting_on_lock(_call, 0), do: flunk("the second call never waited for the lock")

  def await_waiting_on_lock(call, attempts) do
    if result = Task.yield(call, 0), do: flunk("the second call did not wait: #{inspect(result)}")

    %{rows: [[waiting]]} =
      run(fn ->
        Repo.query!("""
        SELECT count(*) FROM pg_locks
        WHERE locktype = 'advisory' AND NOT granted
          AND database = (SELECT oid FROM pg_database WHERE datname = current_database())
        """)
      end)

    if waiting == 0 do
      Process.sleep(100)
      await_waiting_on_lock(call, attempts - 1)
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
