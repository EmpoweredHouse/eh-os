defmodule Ehos.TemplateRoleBindingsLockTest do
  # D-161, rule 4, and D-47: an unbinding of the authority of the person who set a role entry,
  # racing the making of the role bindings from it, is either seen by it or waits for it, never
  # neither. Two transactions have to see each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  import Ehos.Unboxed,
    only: [
      await_waiting_on_lock: 2,
      committed_person: 2,
      remove_application: 1,
      remove_on_exit: 1,
      remove_template: 1
    ]

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.RoleBindings
  alias Ehos.TemplateEntries

  @moduletag evidence: "D-161"

  setup {Ehos.Unboxed, :global_bindings_lock}

  setup do
    # Unique beyond this run: other worktrees' tests can share the database, and the cleanup
    # deletes by these names.
    suffix = binary_part(Ecto.UUID.generate(), 0, 8)
    name = "entries#{suffix}"
    template_name = "entries-#{suffix}"

    people =
      remove_on_exit(fn _people ->
        remove_application(name)
        remove_template(template_name)
      end)

    Ehos.Unboxed.run(fn ->
      administrator = committed_person(people, person_fixture())
      bind_role(administrator, "ehos.administrator")
      admin = Scope.for_person(administrator)
      version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), name))
      {:ok, template} = Templates.create(admin, %{"name" => template_name})

      setter = committed_person(people, person_fixture())
      bind_role(setter, "ehos.application_administrator", {:application, version.application_id})
      tester = committed_person(people, person_fixture())

      {:ok, _entry} =
        TemplateEntries.set_role_entry(
          Scope.for_person(setter),
          name,
          template_name,
          tester.id,
          "#{name}.accountant"
        )

      environment =
        Repo.insert!(%Environment{
          name: "entries-#{suffix}",
          type: :ephemeral,
          application_id: version.application_id,
          template_id: template.id,
          created_by_id: administrator.id,
          expires_at: DateTime.add(DateTime.utc_now(:second), 1, :day)
        })

      {:ok, _} = put_in_force(admin, version, environment)

      setters =
        Repo.get_by!(RoleBinding, principal_id: setter.id, role: "ehos.application_administrator")

      %{admin: admin, environment: environment, setters: setters, tester: tester, name: name}
    end)
  end

  defp given(c) do
    Ehos.Unboxed.run(fn ->
      {Repo.all(from b in RoleBinding, where: b.environment_id == ^c.environment.id),
       Repo.one!(
         from e in Event,
           where:
             e.action == "role_binding.bind_from_template" and
               e.environment_id == ^c.environment.id
       )}
    end)
  end

  test "an unbinding of the setter's authority that commits first is seen, and the entry skipped",
       c do
    holder = Ehos.Unboxed.hold(fn -> {:ok, _} = RoleBindings.unbind(c.admin, c.setters.id) end)

    {giving, backend} =
      Ehos.Unboxed.async(fn -> TemplateEntries.give_role_bindings(c.admin, c.environment.id) end)

    await_waiting_on_lock(giving, backend)
    Ehos.Unboxed.commit(holder)

    assert Task.await(giving) == {:ok, []}
    assert {[], event} = given(c)

    assert event.details["skipped"] == [
             %{
               "person" => c.tester.id,
               "role" => "#{c.name}.accountant",
               "set_by" => c.setters.principal_id,
               "reason" => "setter_lost_authority"
             }
           ]
  end

  test "an unbinding of the setter's authority waits for the role bindings being made", c do
    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, [_bound]} = TemplateEntries.give_role_bindings(c.admin, c.environment.id)
      end)

    {unbinding, backend} =
      Ehos.Unboxed.async(fn -> RoleBindings.unbind(c.admin, c.setters.id) end)

    await_waiting_on_lock(unbinding, backend)
    Ehos.Unboxed.commit(holder)

    assert {:ok, _} = Task.await(unbinding)
    assert {[binding], event} = given(c)

    assert {binding.principal_id, binding.from_template_id} ==
             {c.tester.id, c.environment.template_id}

    assert event.details["skipped"] == []
  end

  test "an environment that got its role bindings already does not wait for D-47's lock", c do
    {:ok, [_bound]} =
      Ehos.Unboxed.run(fn -> TemplateEntries.give_role_bindings(c.admin, c.environment.id) end)

    # A change of role bindings held open: the exclusive lock, which a second giving would wait for.
    holder = Ehos.Unboxed.hold(fn -> :ok = Ehos.Authority.lock_bindings() end)

    {giving, _backend} =
      Ehos.Unboxed.async(fn -> TemplateEntries.give_role_bindings(c.admin, c.environment.id) end)

    assert Task.await(giving, 2_000) == {:ok, []}
    Ehos.Unboxed.commit(holder)
  end
end
