defmodule Ehos.RoleBindingsLockTest do
  # Two transactions have to see each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.Unboxed, only: [await_waiting_on_lock: 2, remove_people: 1]

  alias Ehos.Accounts.Scope
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding
  alias Ehos.RoleBindings

  @moduletag evidence: "D-47"

  setup {Ehos.Unboxed, :global_bindings_lock}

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

    {binding, backend} =
      Ehos.Unboxed.async(fn ->
        RoleBindings.bind(
          Scope.for_person(binder),
          target.id,
          "ehos.platform_operator",
          :platform
        )
      end)

    # Without the lock the binder's binding, not yet removed for anyone else, would still count.
    await_waiting_on_lock(binding, backend)
    Ehos.Unboxed.commit(holder)

    assert Task.await(binding) == {:error, :forbidden}

    Ehos.Unboxed.run(fn ->
      refute Authority.allowed?(target, "ehos.environment.manage", :platform)
    end)
  end

  test "a binding waits for its principal's disabling, and is then refused (#726)", %{
    remover: disabler,
    binder: binder,
    target: target
  } do
    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, _} = Ehos.Accounts.disable_person(Scope.for_person(disabler), target)
      end)

    {binding, backend} =
      Ehos.Unboxed.async(fn ->
        RoleBindings.bind(
          Scope.for_person(binder),
          target.id,
          "ehos.platform_operator",
          :platform
        )
      end)

    # Without the lock first, the target, not yet disabled for anyone else, would be bound a role
    # that comes into force once they are enabled again.
    await_waiting_on_lock(binding, backend)
    Ehos.Unboxed.commit(holder)

    assert Task.await(binding) == {:error, :unknown_principal}

    Ehos.Unboxed.run(fn ->
      refute Repo.get_by(RoleBinding, principal_id: target.id)
    end)
  end

  test "a binding of an agent waits for its owner's disabling, and is then refused (#726)", %{
    remover: disabler,
    binder: binder,
    target: owner
  } do
    agent =
      Ehos.Unboxed.run(fn ->
        bind_role(owner, "ehos.platform_operator")
        {:ok, agent} = Ehos.Agents.create_agent(Scope.for_person(owner), "operator")
        agent
      end)

    on_exit(fn ->
      Ehos.Unboxed.run(fn -> Repo.delete!(agent) end)
      remove_people([agent.id])
    end)

    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, _} = Ehos.Accounts.disable_person(Scope.for_person(disabler), owner)
      end)

    {binding, backend} =
      Ehos.Unboxed.async(fn ->
        RoleBindings.bind(Scope.for_person(binder), agent.id, "ehos.platform_operator", :platform)
      end)

    await_waiting_on_lock(binding, backend)
    Ehos.Unboxed.commit(holder)

    # Read before the lock, the owner not yet disabled would let the agent through as someone, and
    # it would be refused only later, as beyond its owner.
    assert Task.await(binding) == {:error, :unknown_principal}

    Ehos.Unboxed.run(fn ->
      refute Repo.get_by(RoleBinding, principal_id: agent.id)
    end)
  end

  test "disabling waits for a binding of the same person, which then grants nothing (#726)", %{
    remover: disabler,
    binder: binder,
    target: target
  } do
    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, _} =
          RoleBindings.bind(
            Scope.for_person(binder),
            target.id,
            "ehos.platform_operator",
            :platform
          )
      end)

    {disabling, backend} =
      Ehos.Unboxed.async(fn ->
        Ehos.Accounts.disable_person(Scope.for_person(disabler), target)
      end)

    await_waiting_on_lock(disabling, backend)
    Ehos.Unboxed.commit(holder)

    assert {:ok, _} = Task.await(disabling)

    Ehos.Unboxed.run(fn ->
      assert Repo.get_by(RoleBinding, principal_id: target.id)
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

    {disabling, backend} =
      Ehos.Unboxed.async(fn ->
        Ehos.Accounts.disable_person(Scope.for_person(disabler), target)
      end)

    # Without the lock first, the disabler's binding, not yet removed for anyone else, would count.
    await_waiting_on_lock(disabling, backend)
    Ehos.Unboxed.commit(holder)

    assert Task.await(disabling) == {:error, :forbidden}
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

    {enabling, backend} =
      Ehos.Unboxed.async(fn -> Ehos.Accounts.enable_person(Scope.for_person(enabler), target) end)

    await_waiting_on_lock(enabling, backend)
    Ehos.Unboxed.commit(holder)

    assert Task.await(enabling) == {:error, :forbidden}
  end
end
