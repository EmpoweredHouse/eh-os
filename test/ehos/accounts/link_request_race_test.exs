defmodule Ehos.Accounts.LinkRequestRaceTest do
  # Two transactions have to see each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.Unboxed, only: [await_waiting_on_lock: 3, commit: 1, hold: 1, remove_people: 1]

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, PersonToken, Scope}
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Unboxed

  @moduletag evidence: "FM-21"

  setup {Ehos.Unboxed, :global_bindings_lock}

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

  # Neither waits for the other: the login page takes no lock a stranger could hold a disabling
  # up with. Its link commits after the disabling deleted every token, and outlives it.
  test "a link asked for while the person is being disabled never signs them in", %{
    scope: scope,
    person: person
  } do
    holder = hold(fn -> {:ok, _} = Accounts.disable_person(scope, person) end)
    assert {:ok, _person} = Unboxed.run(fn -> request_link(person) end)
    commit(holder)

    assert_link_never_signs_in(scope, person)
  end

  test "a link asked for just before the person is disabled never signs them in", %{
    scope: scope,
    person: person
  } do
    holder = hold(fn -> {:ok, _} = request_link(person) end)
    assert {:ok, _disabled} = Unboxed.run(fn -> Accounts.disable_person(scope, person) end)
    commit(holder)

    assert_link_never_signs_in(scope, person)
  end

  test "two re-enablings at once re-enable the person once", %{scope: scope, person: person} do
    {:ok, _disabled} = Unboxed.run(fn -> Accounts.disable_person(scope, person) end)
    disabled = Unboxed.run(fn -> Accounts.get_person!(person.id) end)

    holder = hold(fn -> {:ok, _} = Accounts.enable_person(scope, disabled) end)

    # Without a lock the second would read them as disabled too, and delete the tokens of
    # whoever signed in after the first. It now waits on the bindings' lock, taken first (D-47),
    # before the row lock that stood alone before.
    {second, backend} = Unboxed.async(fn -> Accounts.enable_person(scope, disabled) end)
    await_waiting_on_lock(second, backend, "advisory")

    commit(holder)
    assert {:ok, _person} = Task.await(second)

    Unboxed.run(fn ->
      rows =
        Repo.all(
          from e in Event, where: e.action == "person.enable" and e.subject_id == ^person.id
        )

      assert rows |> Enum.map(& &1.details["already_enabled"]) |> Enum.sort() == [false, true]
    end)
  end

  # A token's insert takes a key share on the person's row, which the login page's link does too:
  # the lock these take must not wait for it.
  test "a re-enabling and a password change do not wait for a token being made", %{
    scope: scope,
    person: person
  } do
    {:ok, _disabled} = Unboxed.run(fn -> Accounts.disable_person(scope, person) end)
    disabled = Unboxed.run(fn -> Accounts.get_person!(person.id) end)

    holder = hold(fn -> Ehos.AccountsFixtures.person_session_token(disabled) end)

    enabling =
      Task.async(fn -> Unboxed.run(fn -> Accounts.enable_person(scope, disabled) end) end)

    assert {:ok, {:ok, _enabled}} = Task.yield(enabling, 2_000)
    commit(holder)

    enabled = Unboxed.run(fn -> Accounts.get_person!(person.id) end)
    holder = hold(fn -> Ehos.AccountsFixtures.person_session_token(enabled) end)

    changing =
      Task.async(fn ->
        Unboxed.run(fn ->
          Accounts.update_person_password(Scope.for_person(enabled), %{
            password: "a new password of some length"
          })
        end)
      end)

    assert {:ok, {:ok, _changed}} = Task.yield(changing, 2_000)
    commit(holder)
  end

  defp assert_link_never_signs_in(scope, person) do
    assert_received {:link, token}

    Unboxed.run(fn ->
      assert Accounts.login_person_by_magic_link(token) == {:error, :not_found}

      {:ok, enabled} = Accounts.enable_person(scope, Accounts.get_person!(person.id))
      refute Person.disabled?(enabled)

      assert Accounts.login_person_by_magic_link(token) == {:error, :not_found}
      refute Repo.get_by(PersonToken, person_id: person.id)
    end)
  end

  # The link's token is sent to the test, from whichever process asks for it.
  defp request_link(person) do
    test = self_or_caller()

    Accounts.request_login_link(nil, person.email, fn token ->
      send(test, {:link, token})
      "https://ehos.test/people/log-in/#{token}"
    end)
  end

  defp self_or_caller, do: List.last(Process.get(:"$callers", [self()]))
end
