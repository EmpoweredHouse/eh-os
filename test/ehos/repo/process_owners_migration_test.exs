defmodule Ehos.Repo.ProcessOwnersMigrationTest do
  # #554's migration, run again inside the test's transaction: it takes role bindings' lock, so no
  # other test may run beside it.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding

  @moduletag evidence: "D-105"

  @version 20_261_017_200_000

  setup do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)
  end

  test "removes the process owner bound in an environment that is not production, recorded, and nothing else" do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    application_id = submit_manifest!(administrator).application_id
    staging = environment_fixture()
    production = environment_fixture(%{type: "production"})
    grace = person_fixture()

    # As the refusal never let them be made since; inserted past it.
    bound = fn role, environment ->
      Repo.insert!(%RoleBinding{
        principal_id: grace.id,
        role: role,
        application_id: environment && application_id,
        environment_id: environment && environment.id,
        granted_by_id: administrator.id
      })
    end

    outside = bound.("ehos.process_owner", staging)

    kept = [
      bound.("ehos.process_owner", production),
      bound.("ehos.process_owner", nil),
      bound.("ehos.log_reader", staging),
      Repo.insert!(%RoleBinding{
        principal_id: grace.id,
        role: "ehos.process_owner",
        application_id: application_id,
        granted_by_id: administrator.id
      })
    ]

    Ecto.Migrator.run(Repo, :down, to: @version, log: false, migration_lock: false)
    Ecto.Migrator.run(Repo, :up, to: @version, log: false, migration_lock: false)

    refute Repo.get(RoleBinding, outside.id)
    for binding <- kept, do: assert(Repo.get(RoleBinding, binding.id))

    assert [%Event{} = event] =
             Repo.all(from e in Event, where: e.action == "role_binding.unbind")

    assert %{via: :governance, outcome: :allowed, actor_id: nil, capability: nil} = event
    assert event.subject_id == grace.id
    assert event.application_id == application_id
    assert event.environment_id == staging.id

    assert %{
             "binding_id" => id,
             "role" => "ehos.process_owner",
             "granted_by" => granted_by,
             "because" => "production_only",
             "granted_at" => _at
           } = event.details

    assert id == outside.id
    assert granted_by == administrator.id
  end
end
