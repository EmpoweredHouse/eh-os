defmodule Ehos.Repo.BindingsInOtherEnvironmentsMigrationTest do
  # #654's migration, run again inside the test's transaction. It changes the record of migrations
  # and a compiler option, so no other test may run beside it.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Environments.{Environment, Templates}

  @moduletag evidence: "D-98"

  @version 20_261_019_160_000
  @migration "priv/repo/migrations/20261019160000_remove_bindings_in_another_applications_environment.exs"

  setup do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)
  end

  test "removes a binding for an application in another's preview, recorded, and nothing else" do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    submit_manifest!(administrator)
    submit_manifest!(administrator, rename_manifest(manifest_fixture(), "ledger"))
    taxvision = Applications.get_application_by_name("taxvision")
    ledger = Applications.get_application_by_name("ledger")
    grace = person_fixture()

    # Ledger's preview, and an environment that belongs to no application.
    {:ok, template} =
      Templates.create(Scope.for_person(administrator), %{
        "name" => "sandbox"
      })

    previews = environment_fixture()
    expires = DateTime.utc_now() |> DateTime.add(3600) |> DateTime.truncate(:second)

    Repo.update_all(from(e in Environment, where: e.id == ^previews.id),
      set: [application_id: ledger.id, expires_at: expires, template_id: template.id]
    )

    unowned = environment_fixture()

    # As the refusal never let them be made since; inserted past it.
    bound = fn application, environment ->
      Repo.insert!(%RoleBinding{
        principal_id: grace.id,
        role: "ehos.log_reader",
        application_id: application.id,
        environment_id: environment.id,
        granted_by_id: administrator.id
      })
    end

    outside = bound.(taxvision, previews)
    kept = [bound.(ledger, previews), bound.(taxvision, unowned)]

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
    assert event.application_id == taxvision.id
    assert event.environment_id == previews.id

    assert %{"binding_id" => id, "role" => "ehos.log_reader", "because" => "not_its_environment"} =
             event.details

    assert id == outside.id
  end
end
