defmodule Ehos.Repo.GrantTimesMigrationTest do
  # D-226's migration, run again inside the test's transaction. It changes the record of migrations
  # and a compiler option, so no other test may run beside it.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.SubscriptionGrant
  alias Ehos.Deployments

  @moduletag evidence: "D-226"

  @version 20_261_213_225_924
  @migration "priv/repo/migrations/20261213225924_time_the_grants_in_force.exs"
  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)
  end

  test "times each grant held from the migration's own time, naming its version in force" do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    unique = System.unique_integer([:positive])
    publisher = "pub#{unique}"
    event = "#{publisher}.entry_recorded.v1"
    books = "sub#{unique}.books:inbox:read"
    audit = "sub#{unique}.audit:inbox:read"

    {:ok, published} =
      Deployments.deploy(admin, target, @image, Jason.encode!(manifest(publisher, [], true)))

    {:ok, subscribed} =
      Deployments.deploy(
        admin,
        target,
        @image,
        Jason.encode!(manifest("sub#{unique}", [{event, [books, audit]}], false))
      )

    [{migration, _bytecode}] = Code.require_file(@migration)
    :ok = Ecto.Migrator.down(Repo, @version, migration, log: false, migration_lock: false)
    assert Repo.all(SubscriptionGrant) == []

    %{rows: [[before]]} = Repo.query!("SELECT now() AT TIME ZONE 'UTC'")
    :ok = Ecto.Migrator.up(Repo, @version, migration, log: false, migration_lock: false)

    grants =
      Repo.all(
        from g in SubscriptionGrant,
          where: g.application_id in ^[published.application_id, subscribed.application_id],
          order_by: g.engine_consumer
      )

    assert [
             %{event: ^event, engine_consumer: ^audit} = first,
             %{event: ^event, engine_consumer: ^books} = second
           ] = grants

    for grant <- [first, second] do
      assert grant.application_id == subscribed.application_id
      assert grant.environment_id == target.id
      assert grant.manifest_version_id == subscribed.manifest_version_id
      refute DateTime.before?(grant.since, DateTime.from_naive!(before, "Etc/UTC"))
    end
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
