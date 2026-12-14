defmodule Ehos.Repo.VersionWritesMigrationTest do
  # D-228's migration, run again inside the test's transaction, and the trigger it makes. It
  # changes the record of migrations and a compiler option, so no other test may run beside it.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.{SubscriptionGrant, VersionInForce}
  alias Ehos.Deployments

  @moduletag evidence: "D-228"

  @version 20_261_214_100_000
  @migration "priv/repo/migrations/20261214100000_count_the_changes_of_each_version_in_force.exs"
  @v2 "test/support/fixtures/manifests/ledger.v2.json"

  setup do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    unique = System.unique_integer([:positive])
    publisher = "pub#{unique}"
    subscriber = "sub#{unique}"
    admin = Scope.for_person(administrator)
    {:ok, _published} = deploy(admin, target, publisher, [], true, "a")

    %{
      admin: admin,
      target: target,
      subscriber: subscriber,
      subscribes: [{"#{publisher}.entry_recorded.v1", ["#{subscriber}.books:inbox:read"]}]
    }
  end

  test "counts a change of the version in force on the governance plane's upsert, and not the same version",
       c do
    {:ok, first} = deploy(c.admin, c.target, c.subscriber, c.subscribes, false, "a")
    assert writes(first) == 0

    # The same manifest under another image is the same version.
    {:ok, same} = deploy(c.admin, c.target, c.subscriber, c.subscribes, false, "b")
    assert same.manifest_version_id == first.manifest_version_id
    assert writes(same) == 0

    {:ok, other} = deploy(c.admin, c.target, c.subscriber, [], false, "c")
    refute other.manifest_version_id == first.manifest_version_id
    assert writes(other) == 1
  end

  test "counts every grant at its version in force's count, so the first write after it keeps every time",
       c do
    {:ok, first} = deploy(c.admin, c.target, c.subscriber, c.subscribes, false, "a")
    {:ok, _without} = deploy(c.admin, c.target, c.subscriber, [], false, "b")
    {:ok, _again} = deploy(c.admin, c.target, c.subscriber, c.subscribes, false, "c")
    assert writes(first) == 2
    [grant] = grants(first)

    [{migration, _bytecode}] = Code.require_file(@migration)
    :ok = Ecto.Migrator.down(Repo, @version, migration, log: false, migration_lock: false)
    :ok = Ecto.Migrator.up(Repo, @version, migration, log: false, migration_lock: false)

    assert writes(first) == 0
    assert [%SubscriptionGrant{writes: 0, revoked: false, since: since}] = grants(first)
    assert since == grant.since

    # Another version that keeps the grant.
    [{event, [books]}] = c.subscribes
    kept = [{event, [books, "#{c.subscriber}.audit:inbox:read"]}]
    {:ok, more} = deploy(c.admin, c.target, c.subscriber, kept, false, "d")
    assert writes(more) == 1

    assert %SubscriptionGrant{since: ^since} =
             Enum.find(grants(more), &(&1.engine_consumer == books))
  end

  defp writes(deployment) do
    Repo.one!(
      from f in VersionInForce,
        where:
          f.application_id == ^deployment.application_id and
            f.environment_id == ^deployment.environment_id,
        select: f.writes
    )
  end

  defp grants(deployment),
    do:
      Repo.all(from g in SubscriptionGrant, where: g.application_id == ^deployment.application_id)

  defp deploy(admin, target, name, subscribes, publishes?, digest) do
    image = "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 63) <> digest

    with {:ok, deployment} <-
           Deployments.deploy(
             admin,
             target,
             image,
             Jason.encode!(manifest(name, subscribes, publishes?))
           ),
         do: {:ok, Repo.reload!(deployment)}
  end

  defp manifest(name, subscribes, publishes?) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> rename_manifest_v2(name)
    |> Map.put("schema", "ehos.manifest/v10")
    |> put_in(
      ["offers", "publishes"],
      if(publishes?,
        do: [
          %{
            "name" => "#{name}.entry_recorded.v1",
            "fields" => [%{"name" => "entry_id", "type" => "string"}],
            "idempotent_on" => ["entry_id"]
          }
        ],
        else: []
      )
    )
    |> put_in(
      ["needs", "subscribes"],
      for({event, consumers} <- subscribes, do: %{"name" => event, "consumers" => consumers})
    )
  end
end
