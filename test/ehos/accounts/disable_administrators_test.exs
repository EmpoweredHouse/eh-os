defmodule Ehos.Accounts.DisableAdministratorsTest do
  # Two transactions have to see each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.Unboxed, only: [await_waiting_on_lock: 2, remove_people: 1]

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Authority.RoleBinding

  @moduletag evidence: "D-37"

  setup {Ehos.Unboxed, :global_bindings_lock}

  setup do
    [first, second] =
      Ehos.Unboxed.run(fn ->
        Enum.map(1..2, fn _ ->
          {:ok, person} =
            Accounts.register_person(%{email: "disable-admin-#{System.unique_integer()}@x.com"})

          Repo.insert!(%RoleBinding{principal_id: person.id, role: "ehos.administrator"})
          person
        end)
      end)

    on_exit(fn -> remove_people([first.id, second.id]) end)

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
        Ehos.Unboxed.run(fn ->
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

    # The second still holds ehos.people.manage as far as it could see, since the first has not
    # committed. Without the lock it would disable the first, and nobody would administer. With it
    # (D-47: taken before the disabler's own authority is read), it acts once the first has
    # committed, when it is disabled and holds nothing.
    {counter, backend} =
      Ehos.Unboxed.async(fn -> Accounts.disable_person(Scope.for_person(second), first) end)

    await_waiting_on_lock(counter, backend)

    send(holder.pid, :commit)
    assert Task.await(holder) == {:ok, :committed}
    assert Task.await(counter) == {:error, :forbidden}

    Ehos.Unboxed.run(fn ->
      refute Person.disabled?(Repo.get!(Person, first.id))
      assert Person.disabled?(Repo.get!(Person, second.id))
    end)
  end
end
