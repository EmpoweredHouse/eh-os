defmodule Ehos.Accounts.LinkRequestRaceTest do
  # Two transactions have to see each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.Unboxed, only: [await_waiting_on_lock: 1, remove_people: 1]

  alias Ehos.Accounts
  alias Ehos.Accounts.{PersonToken, Scope}
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Unboxed

  @moduletag evidence: "FM-21"

  setup do
    [administrator, person] =
      Unboxed.run(fn ->
        for n <- 1..2 do
          {:ok, person} =
            Accounts.register_person(%{email: "link-race-#{System.unique_integer()}@x.com"})

          if n == 1,
            do: Repo.insert!(%RoleBinding{principal_id: person.id, role: "ehos.administrator"})

          person
        end
      end)

    on_exit(fn -> remove_people([administrator.id, person.id]) end)

    %{scope: Scope.for_person(administrator), person: person}
  end

  test "a link asked for while the person is being disabled waits, and is refused", %{
    scope: scope,
    person: person
  } do
    holder = hold(fn -> {:ok, _} = Accounts.disable_person(scope, person) end)

    # Without the lock the request would read the person before the disabling commits, and mail
    # a link whose token outlives it: once they are re-enabled, it would sign them in.
    request = Task.async(fn -> Unboxed.run(fn -> request_link(person) end) end)
    await_waiting_on_lock(request)

    commit(holder)
    assert Task.await(request) == {:error, :disabled}

    Unboxed.run(fn ->
      refute Repo.get_by(PersonToken, person_id: person.id, context: "login")

      assert %Event{outcome: :refused, reason: "disabled"} =
               Repo.get_by(Event, action: "session.link_request", subject_id: person.id)
    end)
  end

  test "a link asked for first is deleted by the disabling that follows", %{
    scope: scope,
    person: person
  } do
    holder = hold(fn -> {:ok, _} = request_link(person) end)

    disabling =
      Task.async(fn -> Unboxed.run(fn -> Accounts.disable_person(scope, person) end) end)

    await_waiting_on_lock(disabling)

    commit(holder)
    assert {:ok, _} = Task.await(disabling)

    Unboxed.run(fn -> refute Repo.get_by(PersonToken, person_id: person.id) end)
  end

  defp request_link(person), do: Accounts.request_login_link(nil, person.email, & &1)

  # Runs `fun` in a transaction that stays open until `commit/1`.
  defp hold(fun) do
    test = self()

    holder =
      Task.async(fn ->
        Unboxed.run(fn ->
          Repo.transact(fn ->
            fun.()
            send(test, :holding)

            receive do
              :commit -> {:ok, :committed}
            end
          end)
        end)
      end)

    assert_receive :holding, 5_000
    holder
  end

  defp commit(holder) do
    send(holder.pid, :commit)
    assert {:ok, :committed} = Task.await(holder)
  end
end
