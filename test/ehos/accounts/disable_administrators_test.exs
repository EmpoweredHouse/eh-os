defmodule Ehos.Accounts.DisableAdministratorsTest do
  # Two transactions have to see each other, so they run outside the sandbox and commit, and the
  # rows are removed afterwards. Committed rows would be visible to other tests: none may run beside
  # this one.
  use Ehos.DataCase, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Authority.RoleBinding

  @moduletag evidence: "D-37"

  setup do
    [first, second] =
      unboxed(fn ->
        Enum.map(1..2, fn _ ->
          {:ok, person} =
            Accounts.register_person(%{email: "disable-admin-#{System.unique_integer()}@x.com"})

          Repo.insert!(%RoleBinding{principal_id: person.id, role: "ehos.administrator"})
          person
        end)
      end)

    on_exit(fn -> unboxed(fn -> remove([first.id, second.id]) end) end)

    %{first: first, second: second}
  end

  test "two administrators disabling each other at once leave one of them enabled", %{
    first: first,
    second: second
  } do
    test = self()

    # The first disables the second and holds its transaction open.
    holder =
      Task.async(fn ->
        unboxed(fn ->
          Repo.transact(fn ->
            {:ok, _} = Accounts.disable_person(Scope.for_person(first), second)
            send(test, :second_disabled)

            receive do
              :commit -> {:ok, :committed}
            end
          end)
        end)
      end)

    assert_receive :second_disabled, 5_000

    # The second still holds ehos.people.manage as far as it can see, since the first has not
    # committed. Without the lock it would disable the first, and nobody would administer.
    counter =
      Task.async(fn ->
        unboxed(fn -> Accounts.disable_person(Scope.for_person(second), first) end)
      end)

    await_waiting_on_lock(counter, 50)

    send(holder.pid, :commit)
    assert {:ok, :committed} = Task.await(holder)
    assert Task.await(counter) == {:error, :last_administrator}

    unboxed(fn ->
      refute Person.disabled?(Repo.get!(Person, first.id))
      assert Person.disabled?(Repo.get!(Person, second.id))
    end)
  end

  defp unboxed(fun), do: Sandbox.unboxed_run(Repo, fun)

  defp await_waiting_on_lock(_call, 0), do: flunk("the second call never waited for the lock")

  defp await_waiting_on_lock(call, attempts) do
    if result = Task.yield(call, 0), do: flunk("the second call did not wait: #{inspect(result)}")

    %{rows: [[waiting]]} =
      unboxed(fn ->
        Repo.query!("SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND NOT granted")
      end)

    if waiting == 0 do
      Process.sleep(100)
      await_waiting_on_lock(call, attempts - 1)
    end
  end

  defp remove(ids) do
    ids = Enum.map(ids, &Ecto.UUID.dump!/1)

    # The audit record refuses deletion (D-39). The tests connect as a superuser, who can turn
    # triggers off for one transaction: nothing the governance plane's own role could do.
    Repo.transact(fn ->
      Repo.query!("SET LOCAL session_replication_role = replica")

      Repo.query!(
        "DELETE FROM audit_events WHERE actor_id = ANY($1) OR subject_id = ANY($1)",
        [ids]
      )

      {:ok, :removed}
    end)

    Repo.query!("DELETE FROM role_bindings WHERE principal_id = ANY($1)", [ids])
    Repo.query!("DELETE FROM people_tokens WHERE person_id = ANY($1)", [ids])
    Repo.query!("DELETE FROM people WHERE id = ANY($1)", [ids])
    Repo.query!("DELETE FROM principals WHERE id = ANY($1)", [ids])
  end
end
