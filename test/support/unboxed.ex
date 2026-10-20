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

  @doc """
  A setup callback for a module that uses this: role bindings' lock is the installation's one
  again, as outside the test suite, until the test exits (`Ehos.Authority.lock_bindings/1`). Only
  a test that is `async: false` may take it, since it changes the application's environment.
  """
  def global_bindings_lock(_context) do
    before = Application.get_env(:ehos, Ehos.Authority, [])
    Application.put_env(:ehos, Ehos.Authority, Keyword.put(before, :bindings_lock, :global))
    ExUnit.Callbacks.on_exit(fn -> Application.put_env(:ehos, Ehos.Authority, before) end)
    :ok
  end

  @doc "Runs `fun` on a connection of its own, outside the sandbox."
  def run(fun), do: Sandbox.unboxed_run(Repo, fun)

  @doc """
  Starts `fun` in a task, on a connection of its own outside the sandbox, and returns the task
  with that connection's backend pid, for `await_waiting_on_lock/3`.
  """
  def async(fun) do
    test = self()

    task =
      Task.async(fn ->
        run(fn ->
          %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()")
          _ = send(test, {:unboxed_backend, self(), backend})
          fun.()
        end)
      end)

    pid = task.pid

    receive do
      {:unboxed_backend, ^pid, backend} -> {task, backend}
    after
      5_000 -> flunk("the call never reached the database")
    end
  end

  @doc """
  Waits until `call`, started by `async/1` on `backend`, is shown waiting on a lock, not merely
  slow: PostgreSQL lists its connection's ungranted request. Fails if `call` finishes first, or
  never waits.

  `locktype` is `"advisory"` for an advisory lock, or `"transactionid"` for a row another
  transaction has locked, which PostgreSQL lists as a wait for that transaction. Only `backend`'s
  own wait counts, not another test's on a server other worktrees share. A connection waits on one
  lock at a time: the one shown is the first the call could not take.
  """
  def await_waiting_on_lock(call, backend, locktype \\ "advisory", attempts \\ 50)

  def await_waiting_on_lock(_call, _backend, _locktype, 0),
    do: flunk("the second call never waited for the lock")

  def await_waiting_on_lock(call, backend, locktype, attempts) do
    # How it ended, not what it answered: a failure's message can reach CI's log, and an answer
    # can hold a credential.
    if result = Task.yield(call, 0),
      do: flunk("the second call did not wait: it finished first (#{elem(result, 0)})")

    %{rows: [[waiting]]} =
      run(fn ->
        Repo.query!(
          "SELECT count(*) FROM pg_locks WHERE pid = $1 AND locktype = $2 AND NOT granted",
          [backend, locktype]
        )
      end)

    if waiting == 0 do
      Process.sleep(100)
      await_waiting_on_lock(call, backend, locktype, attempts - 1)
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

  # The tables whose rows name an application or an environment, besides the audit record's.
  @naming ~w(sign_in_agreements deployments resource_bindings role_bindings versions_in_force)
  @application "(SELECT id FROM applications WHERE name = $1)"
  @environment "(SELECT id FROM environments WHERE name = $1)"

  @doc """
  Removes the application named `name` and every row that names it, in any environment.

  The audit record's rows go with triggers lifted (see `remove_people/1`), and the rest, in the same
  transaction, with every constraint in force again: a row this misses that names the application
  fails the removal, all of it rolled back, rather than being left behind.
  """
  def remove_application(name) do
    removed(
      {"DELETE FROM audit_events WHERE application_id IN #{@application}", [name]},
      # D-123: what its deployments carried, before them, and its graph documents (#774).
      [
        {"DELETE FROM deployment_graph_documents WHERE deployment_id IN " <>
           "(SELECT id FROM deployments WHERE application_id IN #{@application})", [name]},
        {"DELETE FROM graph_documents WHERE application_id IN #{@application}", [name]}
      ] ++
        for(
          table <- @naming,
          do: {"DELETE FROM #{table} WHERE application_id IN #{@application}", [name]}
        ) ++
        [
          {"DELETE FROM sign_in_agreements WHERE client_application_id IN #{@application}",
           [name]},
          {"DELETE FROM manifest_versions WHERE application_id IN #{@application}", [name]},
          {"DELETE FROM applications WHERE name = $1", [name]}
        ]
    )
  end

  @doc """
  Removes the environment named `name` and every row that names it, whichever its application,
  as `remove_application/1` does.
  """
  def remove_environment(name) do
    removed(
      {"DELETE FROM audit_events WHERE environment_id IN #{@environment}", [name]},
      # D-123: what its deployments carried goes before them; the documents are the application's.
      [
        {"DELETE FROM deployment_graph_documents WHERE deployment_id IN " <>
           "(SELECT id FROM deployments WHERE environment_id IN #{@environment})", [name]}
      ] ++
        for(
          table <- @naming,
          do: {"DELETE FROM #{table} WHERE environment_id IN #{@environment}", [name]}
        ) ++
        [{"DELETE FROM environments WHERE name = $1", [name]}]
    )
  end

  @doc """
  Removes sign-in's rows for the client `client_id`: its refresh tokens, its client assertions,
  its codes, spent ones found by whom they were for among `person_ids`, and the audit record's
  rows that name the client.
  """
  def remove_sign_ins(client_id, person_ids) do
    removed(
      {"DELETE FROM audit_events WHERE details->>'client_id' = $1", [client_id]},
      [
        {"DELETE FROM sign_in_refresh_tokens WHERE data->>'client_id' = $1", [client_id]},
        # A spent code keeps no data, only whom it was for.
        {"DELETE FROM sign_in_codes WHERE consumed_meta->>'subject' = ANY($1) " <>
           "OR data->>'client_id' = $2", [person_ids, client_id]},
        {"DELETE FROM sign_in_client_assertions WHERE client_id = $1", [client_id]}
      ]
    )
  end

  @doc """
  Removes the codes `codes` by their hashes. A code a refused exchange spent keeps neither its
  context nor whom it was for, so `remove_sign_ins/2` cannot find it.
  """
  def remove_codes(codes) do
    hashes = Enum.map(codes, &Attesto.Secret.hash/1)
    run(fn -> Repo.query!("DELETE FROM sign_in_codes WHERE code_hash = ANY($1)", [hashes]) end)
    :ok
  end

  # One transaction: a statement that fails rolls the audit record's rows back with the rest.
  defp removed(audit, statements) do
    run(fn -> {:ok, :removed} = Repo.transact(fn -> rows_removed(audit, statements) end) end)
    :ok
  end

  # The audit record refuses deletion (D-39); see remove_people/1. Replica mode also turns off the
  # foreign keys' checks, so it is lifted for the audit record's rows alone.
  defp rows_removed({audit, audit_params}, statements) do
    _ = Repo.query!("SET LOCAL session_replication_role = replica")
    _ = Repo.query!(audit, audit_params)
    _ = Repo.query!("SET LOCAL session_replication_role TO DEFAULT")
    for {statement, params} <- statements, do: _ = Repo.query!(statement, params)
    {:ok, :removed}
  end

  @doc """
  Removes, when the test exits, what `remove` removes, given the ids of the people recorded, and
  then those people; returns the record, which `committed_person/2` adds to. Called before anything is committed, a setup
  failing half way leaves nothing behind.

  The people go last, as the rest names them. If `remove` fails, their role bindings are removed
  all the same, so no administrator is left to later tests, and `remove`'s error is the one
  reported: the people themselves cannot go while a row `remove` left names them.
  """
  def remove_on_exit(remove) do
    {:ok, people} = Agent.start(fn -> [] end)

    ExUnit.Callbacks.on_exit(fn ->
      ids = Agent.get(people, & &1)
      :ok = Agent.stop(people)
      removed_first(remove, ids)
      remove_people(ids)
    end)

    people
  end

  @doc "Records `person`, committed, for `remove_on_exit/1`'s record `people`, and returns it."
  def committed_person(people, person) do
    :ok = Agent.update(people, &[person.id | &1])
    person
  end

  defp removed_first(remove, ids) do
    remove.(ids)
  rescue
    error ->
      ids = Enum.map(ids, &Ecto.UUID.dump!/1)
      run(fn -> Repo.query!("DELETE FROM role_bindings WHERE principal_id = ANY($1)", [ids]) end)
      reraise error, __STACKTRACE__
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
