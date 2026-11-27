defmodule Ehos.RoleBindingsExpireLockTest do
  # D-203 and D-47: the removal of role bindings past their end reads without a lock, then
  # decides under the bindings' lock. A role binding extended meanwhile stays, and two removals at
  # once remove and record a role binding once. Two transactions have to see each other: see
  # Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  import Ehos.Unboxed,
    only: [
      await_waiting_on_lock: 2,
      committed_person: 2,
      remove_application: 1,
      remove_environment: 1,
      remove_on_exit: 1
    ]

  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding
  alias Ehos.RoleBindings

  @moduletag evidence: "D-203"

  setup {Ehos.Unboxed, :global_bindings_lock}

  setup do
    # Unique beyond this run: other worktrees' tests can share the database, and the cleanup
    # deletes by these names.
    name = "expire#{binary_part(Ecto.UUID.generate(), 0, 8)}"

    people =
      remove_on_exit(fn _people ->
        remove_environment(name)
        remove_application(name)
      end)

    Ehos.Unboxed.run(fn ->
      person = committed_person(people, person_fixture())
      application = Repo.insert!(%Application{name: name})
      production = environment_fixture(%{name: name, type: "production"})

      binding =
        Repo.insert!(%RoleBinding{
          principal_id: person.id,
          role: "ehos.data_reader",
          application_id: application.id,
          environment_id: production.id,
          expires_at: DateTime.add(DateTime.utc_now(:second), -60),
          reason: "Check the invoices of support ticket 4711"
        })

      %{binding: binding}
    end)
  end

  test "keeps a role binding extended between the removal's read and its delete", c do
    now = DateTime.utc_now(:second)

    holder =
      Ehos.Unboxed.hold(fn ->
        :ok = Authority.lock_bindings()

        c.binding
        |> Ecto.Changeset.change(expires_at: DateTime.add(now, 3_600))
        |> Repo.update!()
      end)

    {expiring, backend} = Ehos.Unboxed.async(fn -> RoleBindings.expire_ended(now) end)

    await_waiting_on_lock(expiring, backend)
    Ehos.Unboxed.commit(holder)

    # Only this test's role binding counts: the removal takes every ended one it finds.
    assert {:ok, removed} = Task.await(expiring)
    refute Enum.any?(removed, &(&1.id == c.binding.id))
    assert {[%RoleBinding{}], []} = state(c.binding)
  end

  test "two removals at once remove a role binding and record it once", c do
    now = DateTime.utc_now(:second)
    test = self()

    # The first removal holds the lock until its transaction commits; the second waits for it.
    # Three connections at most, as the pool in CI has room for.
    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, removed} = RoleBindings.expire_ended(now)
        send(test, {:first, removed})
      end)

    {second, backend} = Ehos.Unboxed.async(fn -> RoleBindings.expire_ended(now) end)

    await_waiting_on_lock(second, backend)
    Ehos.Unboxed.commit(holder)

    assert_received {:first, first}
    assert {:ok, again} = Task.await(second)

    assert Enum.count(first ++ again, &(&1.id == c.binding.id)) == 1
    assert {[], [%Event{outcome: :allowed}]} = state(c.binding)
  end

  # The role binding, if it is still there, and its removal's records.
  defp state(%RoleBinding{id: id, principal_id: principal_id}) do
    Ehos.Unboxed.run(fn ->
      {Repo.all(from b in RoleBinding, where: b.id == ^id),
       Repo.all(
         from e in Event,
           where: e.action == "role_binding.expire" and e.subject_id == ^principal_id
       )}
    end)
  end
end
