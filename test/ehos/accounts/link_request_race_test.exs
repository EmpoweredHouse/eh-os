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

  # The log-in page asks for a link for anyone's address: a change of password must not wait for
  # its token, which takes only a key share on the person's row.
  test "a password change does not wait for a link being asked for", %{person: person} do
    holder = hold(fn -> {:ok, _} = request_link(person) end)

    assert {:ok, {_changed, _ended}} =
             Unboxed.run(fn ->
               Accounts.update_person_password(Scope.for_person(person), %{
                 password: "a new password of some length"
               })
             end)

    commit(holder)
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

  # #2823: a session being started holds the person's row as a change of password does, so the
  # change waits for it and then ends it. Only someone who passed a first factor starts one.
  test "a password change waits for a session being started, and ends it", %{person: person} do
    checked = Accounts.authenticated(person, :mailbox)
    test = self()

    holder =
      hold(fn ->
        {:ok, token} = Accounts.generate_person_session_token(checked, nil, "magic_link")
        send(test, {:session, token})
      end)

    assert_received {:session, token}

    {changing, backend} =
      Unboxed.async(fn ->
        Accounts.update_person_password(Scope.for_person(person), %{
          password: "a new password of some length"
        })
      end)

    await_waiting_on_lock(changing, backend, "transactionid")
    commit(holder)

    assert {:ok, {_changed, [_ended]}} = Task.await(changing)
    assert Unboxed.run(fn -> Accounts.get_person_by_session_token(token) end) == nil
  end

  # And a session started after the change committed, from a password checked before it, is
  # refused.
  test "a session from a password checked before a change is refused", %{person: person} do
    checked = Accounts.authenticated(person, :password)

    holder =
      hold(fn ->
        {:ok, _changed} =
          Accounts.update_person_password(Scope.for_person(person), %{
            password: "a new password of some length"
          })
      end)

    {starting, backend} =
      Unboxed.async(fn -> Accounts.generate_person_session_token(checked, nil, "password") end)

    await_waiting_on_lock(starting, backend, "transactionid")
    commit(holder)

    assert Task.await(starting) == {:error, :changed}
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
