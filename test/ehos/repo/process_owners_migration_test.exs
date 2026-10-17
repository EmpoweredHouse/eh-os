defmodule Ehos.Repo.ProcessOwnersMigrationTest do
  # #554's migration, run again inside the test's transaction. It changes the record of migrations
  # and a compiler option, so no other test may run beside it.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding

  @moduletag evidence: "D-105"

  @version 20_261_017_200_000
  @migration "priv/repo/migrations/20261017200000_remove_process_owners_outside_production.exs"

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

    # This migration alone, whatever came after it.
    [{migration, _bytecode}] = Code.require_file(@migration)
    :ok = Ecto.Migrator.down(Repo, @version, migration, log: false, migration_lock: false)
    :ok = Ecto.Migrator.up(Repo, @version, migration, log: false, migration_lock: false)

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
             "granted_at" => granted_at
           } = event.details

    assert id == outside.id
    assert granted_by == administrator.id
    assert {:ok, granted_at_utc, 0} = DateTime.from_iso8601(granted_at)
    assert granted_at_utc == DateTime.truncate(outside.inserted_at, :second)
  end
end
