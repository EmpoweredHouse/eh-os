defmodule Ehos.AuthorityFirstAdministratorTest do
  # Two transactions have to see each other, so they run outside the sandbox and commit, and the
  # rows are removed afterwards. Committed rows would be visible to other tests: none may run beside
  # this one.
  use Ehos.DataCase, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Ehos.Accounts
  alias Ehos.Authority

  @moduletag evidence: "D-37"

  setup do
    [first, second] = unboxed(fn -> Enum.map(1..2, fn _ -> register() end) end)

    on_exit(fn -> unboxed(fn -> remove([first.id, second.id]) end) end)

    %{first: first, second: second}
  end

  test "an invitation waits for one in progress, and then makes no second administrator", %{
    first: first,
    second: second
  } do
    test = self()

    # The first invitation binds its administrator and holds its transaction open.
    holder =
      Task.async(fn ->
        unboxed(fn ->
          Repo.transact(fn ->
            {:ok, :bound} = Authority.bind_first_administrator(first)
            send(test, :first_bound)

            receive do
              :commit -> {:ok, :committed}
            end
          end)
        end)
      end)

    assert_receive :first_bound, 5_000

    second_call =
      Task.async(fn -> unboxed(fn -> Authority.bind_first_administrator(second) end) end)

    # Without the lock it would see no administrator (the first is not committed) and bind one.
    # It is shown waiting on the lock, not merely slow: PostgreSQL lists its ungranted request.
    await_waiting_on_lock(second_call, 50)

    send(holder.pid, :commit)
    assert {:ok, :committed} = Task.await(holder)
    assert {:ok, :administrator_exists} = Task.await(second_call)

    unboxed(fn ->
      assert Authority.allowed?(first, "ehos.people.manage", :platform)
      refute Authority.allowed?(second, "ehos.people.manage", :platform)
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

  defp register do
    {:ok, person} =
      Accounts.register_person(%{email: "first-admin-#{System.unique_integer()}@example.com"})

    person
  end

  defp remove(ids) do
    ids = Enum.map(ids, &Ecto.UUID.dump!/1)
    Repo.query!("DELETE FROM role_bindings WHERE principal_id = ANY($1)", [ids])
    Repo.query!("DELETE FROM people WHERE id = ANY($1)", [ids])
    Repo.query!("DELETE FROM principals WHERE id = ANY($1)", [ids])
  end
end
