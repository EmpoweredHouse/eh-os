defmodule Ehos.RoleBindingsLockTest do
  # Two transactions have to see each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.Unboxed, only: [await_waiting_on_lock: 1, remove_people: 1]

  alias Ehos.Accounts.Scope
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding
  alias Ehos.RoleBindings

  @moduletag evidence: "D-47"

  setup do
    {remover, binder, target, binders_binding} =
      Ehos.Unboxed.run(fn ->
        remover = person_fixture()
        bind_role(remover, "ehos.administrator")
        binder = person_fixture()
        bind_role(binder, "ehos.administrator")
        target = person_fixture()

        binding =
          Repo.get_by!(RoleBinding, principal_id: binder.id, role: "ehos.administrator")

        {remover, binder, target, binding}
      end)

    on_exit(fn -> remove_people([remover.id, binder.id, target.id]) end)

    %{remover: remover, binder: binder, target: target, binders_binding: binders_binding}
  end

  test "a binding waits for the removal of the binder's own binding, and is then refused", %{
    remover: remover,
    binder: binder,
    target: target,
    binders_binding: binders_binding
  } do
    # The binder's own administrator binding is removed, in a transaction held open.
    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, _} = RoleBindings.unbind(Scope.for_person(remover), binders_binding.id)
      end)

    binding =
      Task.async(fn ->
        Ehos.Unboxed.run(fn ->
          RoleBindings.bind(
            Scope.for_person(binder),
            target.id,
            "ehos.platform_operator",
            :platform
          )
        end)
      end)

    # Without the lock the binder's binding, not yet removed for anyone else, would still count.
    await_waiting_on_lock(binding)
    Ehos.Unboxed.commit(holder)

    assert {:error, :forbidden} = Task.await(binding)

    Ehos.Unboxed.run(fn ->
      refute Authority.allowed?(target, "ehos.environment.manage", :platform)
    end)
  end

  test "disabling waits for the removal of the disabler's own binding, and is then refused", %{
    remover: remover,
    binder: disabler,
    target: target,
    binders_binding: disablers_binding
  } do
    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, _} = RoleBindings.unbind(Scope.for_person(remover), disablers_binding.id)
      end)

    disabling =
      Task.async(fn ->
        Ehos.Unboxed.run(fn ->
          Ehos.Accounts.disable_person(Scope.for_person(disabler), target)
        end)
      end)

    # Without the lock first, the disabler's binding, not yet removed for anyone else, would count.
    await_waiting_on_lock(disabling)
    Ehos.Unboxed.commit(holder)

    assert {:error, :forbidden} = Task.await(disabling)
  end

  test "re-enabling waits for the removal of the enabler's own binding, and is then refused", %{
    remover: remover,
    binder: enabler,
    target: target,
    binders_binding: enablers_binding
  } do
    Ehos.Unboxed.run(fn ->
      {:ok, _} = Ehos.Accounts.disable_person(Scope.for_person(remover), target)
    end)

    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, _} = RoleBindings.unbind(Scope.for_person(remover), enablers_binding.id)
      end)

    enabling =
      Task.async(fn ->
        Ehos.Unboxed.run(fn -> Ehos.Accounts.enable_person(Scope.for_person(enabler), target) end)
      end)

    await_waiting_on_lock(enabling)
    Ehos.Unboxed.commit(holder)

    assert {:error, :forbidden} = Task.await(enabling)
  end
end
