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
  again, as outside the test suite, for this test and the processes it starts
  (`Ehos.Authority.lock_bindings/1`, `Ehos.Authority.LockScope`).
  """
  def global_bindings_lock(_context) do
    Hammox.stub(Ehos.Authority.LockScopeMock, :per_connection?, fn -> false end)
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

  `lock` is `"advisory"` for any advisory lock, `{:advisory, {class, text}}` for the one
  `pg_advisory_xact_lock(class, hashtext(text))` takes, or `"transactionid"` for a row another
  transaction has locked, which PostgreSQL lists as a wait for that transaction. Only `backend`'s
  own wait counts, not another test's on a server other worktrees share. A connection waits on one
  lock at a time: the one shown is the first the call could not take, so a test that holds one
  lock and names it here sees the call reach that lock, not wait on another test's before it.
  """
  def await_waiting_on_lock(call, backend, lock \\ "advisory", attempts \\ 50)

  def await_waiting_on_lock(_call, _backend, _lock, 0),
    do: flunk("the second call never waited for the lock")

  def await_waiting_on_lock(call, backend, lock, attempts) do
    # How it ended, not what it answered: a failure's message can reach CI's log, and an answer
    # can hold a credential.
    if result = Task.yield(call, 0),
      do: flunk("the second call did not wait: it finished first (#{elem(result, 0)})")

    %{rows: [[waiting]]} = run(fn -> waits(backend, lock) end)

    if waiting == 0 do
      Process.sleep(100)
      await_waiting_on_lock(call, backend, lock, attempts - 1)
    end
  end

  # PostgreSQL lists a lock of two int4 keys with objsubid 2, the first as classid and the second
  # as objid, each an oid: unsigned, so a negative hashtext shows as itself plus 2^32.
  defp waits(backend, {:advisory, {class, text}}) do
    Repo.query!(
      """
      SELECT count(*) FROM pg_locks
      WHERE pid = $1 AND locktype = 'advisory' AND NOT granted AND objsubid = 2
        AND classid::bigint = $2 AND objid::bigint = hashtext($3)::bigint & 4294967295
      """,
      [backend, class, text]
    )
  end

  defp waits(backend, locktype) do
    Repo.query!(
      "SELECT count(*) FROM pg_locks WHERE pid = $1 AND locktype = $2 AND NOT granted",
      [backend, locktype]
    )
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

  @doc """
  Removes the application named `name` and every row that names it, in any environment, its
  ephemeral environments' rows among them.

  Which rows those are is read from PostgreSQL's foreign keys, not listed here (#784): every row
  of a table whose key refuses the application's deletion goes first, and the rows naming those
  rows before them. The audit record's go with triggers lifted (see `remove_people/1`), the rest
  with every constraint in force, all in one transaction: a row this cannot remove fails the
  removal, rolled back, rather than being left behind.
  """
  def remove_application(name), do: removed("applications", "name = $1", [name])

  @doc """
  Removes the environment named `name` and every row that names it, whichever its application,
  as `remove_application/1` does.
  """
  def remove_environment(name), do: removed("environments", "name = $1", [name])

  @doc """
  Removes the environment template named `name` and every row that names it, the environments
  made from it among them, as `remove_application/1` does.
  """
  def remove_template(name), do: removed("environment_templates", "name = $1", [name])

  @doc """
  Removes the recipient of the `ei` role named `name` and every row that names it, its keys among
  them, as `remove_application/1` does.
  """
  def remove_recipient(name), do: removed("ei_recipients", "name = $1", [name])

  @doc """
  Removes the fingerprints of the pseudonym keys that the `ei` role's reads pinned, which refuse
  their deletion as the audit record's rows do.
  """
  def remove_pinned_keys,
    do: transacted(fn -> unguarded("DELETE FROM ei_pseudonym_fingerprints", []) end)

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
        {"DELETE FROM sign_in_codes WHERE consumed_meta->>'subject' = ANY($1) " <>
           "OR COALESCE(grant_data, data)->>'client_id' = $2", [person_ids, client_id]},
        {"DELETE FROM sign_in_client_assertions WHERE client_id = $1", [client_id]}
      ]
    )
  end

  @doc """
  Removes the codes `codes` by their hashes.
  """
  def remove_codes(codes) do
    hashes = Enum.map(codes, &Attesto.Secret.hash/1)
    run(fn -> Repo.query!("DELETE FROM sign_in_codes WHERE code_hash = ANY($1)", [hashes]) end)
    :ok
  end

  @doc """
  Removes what the database wrote of changes with no decision beside them (D-266), as every
  fixture and removal a test commits is: the rows of `state_changes`, and their reports in the audit
  record. Each removal of this module ends with it; a test that removes its rows itself calls it
  last. Only tests that are `async: false` commit, so the rows are no other test's.
  """
  def forget_changes do
    run(fn ->
      {:ok, :removed} =
        Repo.transact(fn ->
          :ok =
            audit_removed("DELETE FROM audit_events WHERE action = 'rights.change_outside'", [])

          :ok = audit_removed("DELETE FROM state_changes", [])
          {:ok, :removed}
        end)
    end)

    :ok
  end

  # One transaction: a statement that fails rolls the audit record's rows back with the rest.
  defp removed({audit, audit_params}, statements) do
    transacted(fn ->
      :ok = audit_removed(audit, audit_params)
      for {statement, params} <- statements, do: _ = Repo.query!(statement, params)
    end)
  end

  # A pipeline's trust and a workload are principals too, which the rows naming the application
  # do not name: they go after it, with what names them, found the same way.
  defp removed(table, where, params) do
    transacted(fn ->
      case rows_removed(table, where, params, [table]) do
        [] -> :ok
        ids -> principals_removed(ids)
      end
    end)
  end

  defp transacted(fun) do
    run(fn ->
      {:ok, :removed} =
        Repo.transact(fn ->
          _ = fun.()
          {:ok, :removed}
        end)
    end)

    forget_changes()
  end

  # The rows of `table` that match `where`, after every row naming them, found by the foreign keys
  # that would refuse their deletion; one that cascades or sets null is PostgreSQL's to follow.
  # `path` is the tables on the way here, for a cycle, which this would never finish. Returns the
  # ids of the principals the removed rows were, whose own rows stay.
  defp rows_removed(table, where, params, path) do
    principals =
      for [child, column, key] <- refusing_keys(table),
          reduce: principal_ids(table, where, params) do
        ids ->
          child_where = "#{column} IN (SELECT #{key} FROM #{table} WHERE #{where})"
          ids ++ child_removed(child, child_where, params, path)
      end

    statement = "DELETE FROM #{table} WHERE #{where}"

    _ =
      if table == "audit_events",
        do: audit_removed(statement, params),
        else: Repo.query!(statement, params)

    principals
  end

  # A principal the second walk removed a row of would be left: none is, today.
  defp principals_removed(ids) do
    case rows_removed("principals", "id = ANY($1)", [ids], ["principals"]) do
      [] -> :ok
      more -> flunk("removing principals removed #{length(more)} rows that are principals too")
    end
  end

  # The rows of a table whose id is a principal's (a person, an agent, a workload, a trust).
  defp principal_ids(table, where, params) do
    %{rows: [[principal?]]} =
      Repo.query!(
        """
        SELECT EXISTS (
          SELECT FROM pg_constraint c JOIN pg_attribute a
            ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
          WHERE c.contype = 'f' AND c.conrelid = $1::text::regclass
            AND c.confrelid = 'principals'::regclass AND a.attname = 'id'
        )
        """,
        [table]
      )

    if principal?,
      do: Repo.query!("SELECT id FROM #{table} WHERE #{where}", params).rows |> List.flatten(),
      else: []
  end

  defp child_removed(child, where, params, path) do
    if child in path,
      do: flunk("the foreign keys go round: #{inspect(Enum.reverse([child | path]))}")

    rows_removed(child, where, params, [child | path])
  end

  # The foreign keys that refuse deleting a row of `table`: the referencing table, its column, and
  # the column of `table` it names. Each is of one column; a key of several would not be followed.
  defp refusing_keys(table) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT c.conrelid::regclass::text, quote_ident(a.attname), quote_ident(f.attname),
          cardinality(c.conkey)
        FROM pg_constraint c
        JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
        JOIN pg_attribute f ON f.attrelid = c.confrelid AND f.attnum = c.confkey[1]
        WHERE c.contype = 'f' AND c.confrelid = $1::text::regclass AND c.confdeltype IN ('a', 'r')
        ORDER BY 1, 2
        """,
        [table]
      )

    for [child, column, key, columns] <- rows do
      if columns != 1, do: flunk("#{child}'s key on #{table} has #{columns} columns")
      [child, column, key]
    end
  end

  # The audit record refuses deletion (D-39); see remove_people/1.
  defp audit_removed(statement, params), do: unguarded(statement, params)

  # Replica mode also turns off the foreign keys' checks, so it is on for this statement alone, of
  # a table whose trigger refuses a deletion.
  defp unguarded(statement, params) do
    _ = Repo.query!("SET LOCAL session_replication_role = replica")
    _ = Repo.query!(statement, params)
    _ = Repo.query!("SET LOCAL session_replication_role TO DEFAULT")
    :ok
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
            "DELETE FROM github_accounts WHERE person_id = ANY($1)",
            "DELETE FROM github_link_attempts WHERE person_id = ANY($1)",
            "DELETE FROM people WHERE id = ANY($1)",
            "DELETE FROM principals WHERE id = ANY($1)"
          ],
          do: Repo.query!(statement, [ids])
    end)

    forget_changes()
  end
end
