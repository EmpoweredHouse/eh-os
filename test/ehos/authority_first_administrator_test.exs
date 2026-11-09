defmodule Ehos.AuthorityFirstAdministratorTest do
  # Two transactions have to see each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.Unboxed, only: [await_waiting_on_lock: 2, remove_people: 1]

  alias Ehos.Accounts
  alias Ehos.Authority

  @moduletag evidence: "D-37"

  setup {Ehos.Unboxed, :global_bindings_lock}

  setup do
    [first, second] = Ehos.Unboxed.run(fn -> Enum.map(1..2, fn _ -> register() end) end)

    on_exit(fn -> remove_people([first.id, second.id]) end)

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
        Ehos.Unboxed.run(fn ->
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

    {second_call, backend} =
      Ehos.Unboxed.async(fn -> Authority.bind_first_administrator(second) end)

    # Without the lock it would see no administrator (the first is not committed) and bind one.
    # It is shown waiting on the lock, not merely slow: PostgreSQL lists its ungranted request.
    await_waiting_on_lock(second_call, backend)

    send(holder.pid, :commit)
    assert Task.await(holder) == {:ok, :committed}
    assert Task.await(second_call) == {:ok, :administrator_exists}

    Ehos.Unboxed.run(fn ->
      assert Authority.allowed?(first, "ehos.people.manage", :platform)
      refute Authority.allowed?(second, "ehos.people.manage", :platform)
    end)
  end

  defp register do
    {:ok, person} =
      Accounts.register_person(%{email: "first-admin-#{System.unique_integer()}@example.com"})

    person
  end
end
