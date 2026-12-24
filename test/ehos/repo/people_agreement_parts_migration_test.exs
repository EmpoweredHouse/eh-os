defmodule Ehos.Repo.PeopleAgreementPartsMigrationTest do
  # D-259's migration, rolled back inside the test's transaction. It changes the record of
  # migrations and a compiler option, so no other test may run beside it.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Ehos.ResourcesFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment

  @moduletag evidence: "D-259"

  @version 20_261_224_022_800
  @migration "priv/repo/migrations/20261224022800_add_parts_to_people_agreements.exs"
  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)
  end

  test "rolls back, and applies again, while each deployment in force asks in the old form" do
    deploy("ehos.manifest/v3", "ehos.yaml/v3", "read")

    assert roll_back() == :ok
    refute parts?()
    assert Ecto.Migrator.up(Repo, @version, migration(), log: false, migration_lock: false) == :ok
    assert parts?()
  end

  for state <- Deployment.in_force() do
    @state state

    test "is not rolled back while a deployment that is #{state} asks in the form of v9" do
      # An older EHOS would read it as one that asks for the whole company.
      deploy("ehos.manifest/v11", "ehos.yaml/v9", %{"list" => "application"})
      Repo.update_all(Deployment, set: [state: @state])

      assert_raise Postgrex.Error, ~r/an older EHOS reads as the whole company/, &roll_back/0
    end
  end

  test "rolls back once the deployment that asked in the form of v9 is superseded" do
    deploy("ehos.manifest/v11", "ehos.yaml/v9", %{"list" => "application"})
    Repo.update_all(Deployment, set: [state: :superseded])

    assert roll_back() == :ok
  end

  defp deploy(schema, ehos_yaml, people) do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    document =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> Map.merge(%{"schema" => schema, "ehos_yaml" => ehos_yaml})
      |> put_in(["needs", "people"], people)
      |> Jason.encode!()

    {:ok, _} = Deployments.deploy(Scope.for_person(administrator), target, @image, document)
  end

  defp roll_back,
    do: Ecto.Migrator.down(Repo, @version, migration(), log: false, migration_lock: false)

  defp migration do
    [{migration, _bytecode}] = Code.require_file(@migration) || Code.compile_file(@migration)
    migration
  end

  defp parts? do
    %{rows: [[columns]]} =
      Repo.query!("""
      SELECT count(*) FROM information_schema.columns
      WHERE table_name = 'people_agreements' AND column_name IN ('list', 'checks_capabilities')
      """)

    columns == 2
  end
end
