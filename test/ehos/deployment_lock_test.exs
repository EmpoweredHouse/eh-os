defmodule Ehos.DeploymentLockTest do
  # Two transactions have to see each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GraphDocumentFixtures

  import Ehos.Unboxed,
    only: [
      await_waiting_on_lock: 3,
      committed_person: 2,
      remove_application: 1,
      remove_environment: 1,
      remove_on_exit: 1
    ]

  import Ehos.ClusterMocks
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.DeploymentIdentity
  alias Ehos.Deployments
  alias Ehos.Deployments.{Deployment, Locks}
  alias Ehos.Landscape
  alias Ehos.Landscape.{Document, GraphDocument}

  @moduletag evidence: "D-52"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup {Ehos.Unboxed, :global_bindings_lock}
  setup :set_mox_global
  setup :verify_on_exit!

  setup do
    # Unique beyond this run: other worktrees' tests can share the database, and the cleanup
    # deletes by these names.
    suffix = binary_part(Ecto.UUID.generate(), 0, 8)
    name = "locked#{suffix}"
    environment_name = "locked-#{suffix}"
    # Without a database, so that nothing but the application, its versions and its deployments,
    # with the graph documents one test keeps, is made.
    first = manifest(name, ["#{name}.flag_entry"])
    grown = manifest(name, ["#{name}.flag_entry", "#{name}.record_entry"])

    # An administrator left committed would be every later test's.
    people =
      remove_on_exit(fn _people ->
        remove_application(name)
        remove_environment(environment_name)
      end)

    {admin, environment, grown_version} =
      Ehos.Unboxed.run(fn ->
        administrator = committed_person(people, person_fixture())
        bind_role(administrator, "ehos.administrator")
        admin = Scope.for_person(administrator)
        environment = environment_fixture(%{name: environment_name})

        {:ok, version, :created} = Applications.submit_manifest(admin, first)
        {:ok, _} = put_in_force(admin, version, environment)
        {:ok, grown_version, :created} = Applications.submit_manifest(admin, grown)
        {admin, environment, grown_version}
      end)

    mock_apply_application_ok()
    mock_apply_deployment_ok()

    %{admin: admin, environment: environment, first: first, grown: grown_version, name: name}
  end

  # #782's review: the cleanup deleted the deployments while rows still named them.
  test "the cleanup removes the graph documents an application's deployments carried", c do
    {:ok, kept} = Document.read("ledger", ledger_graph())

    deployment =
      Ehos.Unboxed.run(fn ->
        {:ok, deployment} = Deployments.deploy(c.admin, c.environment, @image, c.first)
        :ok = Landscape.keep(deployment, %{documents: [kept], skipped: []})
        assert [%GraphDocument{}] = Landscape.documents(deployment)
        deployment
      end)

    assert remove_application(c.name) == :ok

    Ehos.Unboxed.run(fn ->
      refute Repo.exists?(
               from g in GraphDocument, where: g.application_id == ^deployment.application_id
             )
    end)
  end

  # #784: the cleanup listed the tables that name an application, and missed some; it now follows
  # the foreign keys, so a pipeline's trust, which names it, goes with it.
  @tag evidence: "#784"
  test "the cleanup removes every row that names the application, a pipeline's trust among them",
       c do
    {application_id, trust_id} =
      Ehos.Unboxed.run(fn ->
        {:ok, deployment} = Deployments.deploy(c.admin, c.environment, @image, c.first)

        {:ok, trust} =
          DeploymentIdentities.trust(c.admin, c.name, %{
            "repository" => "EmpoweredHouse/#{c.name}",
            "repository_owner_id" => 101,
            "repository_id" => System.unique_integer([:positive]),
            "refs" => ["refs/heads/main"]
          })

        {deployment.application_id, trust.id}
      end)

    assert remove_application(c.name) == :ok

    Ehos.Unboxed.run(fn ->
      refute Repo.exists?(
               from d in DeploymentIdentity, where: d.application_id == ^application_id
             )

      refute Repo.exists?(from d in Deployment, where: d.application_id == ^application_id)
      # The trust is a principal too, and goes with it, with the rows that name it.
      trust = Ecto.UUID.dump!(trust_id)
      refute Repo.exists?(from p in "principals", where: p.id == ^trust)
      refute Repo.exists?(from b in "role_bindings", where: b.principal_id == ^trust)

      refute Repo.exists?(
               from e in "audit_events", where: e.actor_id == ^trust or e.subject_id == ^trust
             )
    end)
  end

  test "a deployment confirmed from a preview waits for an activation, and is then refused as changed",
       c do
    {:ok, preview} =
      Ehos.Unboxed.run(fn -> Deployments.preview(c.admin, c.environment, c.first) end)

    # Another version is activated, and its transaction holds the application's row.
    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, _} = put_in_force(c.admin, c.grown, c.environment)
      end)

    {deploy, backend} =
      Ehos.Unboxed.async(fn ->
        Deployments.deploy(c.admin, c.environment, @image, c.first, in_force: preview.in_force)
      end)

    await_waiting_on_lock(deploy, backend, "transactionid")
    Ehos.Unboxed.commit(holder)

    assert Task.await(deploy) == {:error, :changed}

    in_force =
      Ehos.Unboxed.run(fn ->
        Applications.version_in_force(
          Applications.get_application_by_name(c.grown.application.name),
          c.environment
        )
      end)

    assert in_force.id == c.grown.id
  end

  test "a deployment of an application EHOS did not know waits for its creation, and is then refused as changed",
       c do
    name = "fresh#{binary_part(Ecto.UUID.generate(), 0, 8)}"
    document = manifest(name, ["#{name}.flag_entry"])

    on_exit(fn -> remove_application(name) end)

    {:ok, preview} =
      Ehos.Unboxed.run(fn -> Deployments.preview(c.admin, c.environment, document) end)

    assert preview.in_force == nil

    # Someone submits and activates it there meanwhile.
    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, version, :created} = Applications.submit_manifest(c.admin, document)
        {:ok, _} = put_in_force(c.admin, version, c.environment)
      end)

    {deploy, backend} =
      Ehos.Unboxed.async(fn ->
        Deployments.deploy(c.admin, c.environment, @image, document, in_force: nil)
      end)

    await_waiting_on_lock(deploy, backend, "transactionid")
    Ehos.Unboxed.commit(holder)

    assert Task.await(deploy) == {:error, :changed}
  end

  # D-143: the room is counted under the environment's lock, so two deployments that each fit alone
  # and not together are decided one after the other, and the second sees the first.
  @tag evidence: "D-143"
  test "two deployments that fit apart and not together: the second waits, and is refused for room",
       c do
    other = "roomy#{binary_part(Ecto.UUID.generate(), 0, 8)}"
    on_exit(fn -> remove_application(other) end)

    computing = fn document ->
      document
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v8", "ehos_yaml" => "ehos.yaml/v7"})
      |> Map.put("needs", %{"compute" => %{"memory" => "400Mi"}})
      |> Jason.encode!()
    end

    first = computing.(c.first)
    second = computing.(manifest(other, ["#{other}.flag_entry"]))

    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, _deployment} = Deployments.deploy(c.admin, c.environment, @image, first)
      end)

    {deploy, backend} =
      Ehos.Unboxed.async(fn -> Deployments.deploy(c.admin, c.environment, @image, second) end)

    await_waiting_on_lock(deploy, backend, {:advisory, Locks.key(c.environment.id)})
    Ehos.Unboxed.commit(holder)

    assert Task.await(deploy) == {:error, :no_room}
  end

  test "the application's row, held by a deployment, does not stop a version being submitted",
       c do
    holder =
      Ehos.Unboxed.hold(fn ->
        %{} = Applications.lock_application(c.grown.application_id)
      end)

    third = manifest(c.grown.application.name, ["#{c.grown.application.name}.record_entry"])

    submit =
      Task.async(fn ->
        Ehos.Unboxed.run(fn -> Applications.submit_manifest(c.admin, third) end)
      end)

    # FOR UPDATE would make the version's foreign key wait for the holder.
    assert {:ok, {:ok, _version, :created}} = Task.yield(submit, 5_000)
    Ehos.Unboxed.commit(holder)
  end

  # #2053's review: a decision checks the assistant document in force under the object's lock, so a
  # stalled rollout's failure, which puts an older document back in force, waits for it.
  @tag evidence: "#2053"
  test "a stalled rollout's failure waits for a decision holding the object's lock", c do
    deployment =
      Ehos.Unboxed.run(fn -> Deployments.deploy(c.admin, c.environment, @image, c.first) end)
      |> then(fn {:ok, deployment} -> deployment end)

    assert deployment.state == :activating

    holder = Ehos.Unboxed.hold(fn -> {:ok, _} = Locks.held(c.environment, deployment.object) end)

    {reconcile, backend} =
      Ehos.Unboxed.async(fn ->
        Deployments.reconcile(stalled(deployment), pending_after: 30_000)
      end)

    await_waiting_on_lock(reconcile, backend, {:advisory, Locks.key(deployment.object)})
    Ehos.Unboxed.commit(holder)

    assert [%Deployment{state: :failed}] = Task.await(reconcile)
  end

  # The object as the API server returns it once the operator recorded its rollout stalled.
  defp stalled(%Deployment{} = deployment) do
    %{
      deployment.object => %{
        "metadata" => %{"name" => deployment.object, "generation" => 1},
        "spec" => deployment.spec,
        "status" => %{
          "deployment" => deployment.id,
          "stalled" => 1,
          "conditions" => [
            %{
              "type" => "Progressing",
              "status" => "False",
              "reason" => "ProgressDeadlineExceeded",
              "message" => "The rollout did not become ready in time."
            }
          ]
        }
      }
    }
  end

  defp manifest(name, auditor) do
    rename = &String.replace(&1, ~r/\Aledger\./, "#{name}.")

    @v2
    |> File.read!()
    |> Jason.decode!()
    |> Map.put("application", name)
    |> Map.delete("needs")
    |> update_in(["offers", "capabilities"], fn capabilities ->
      Enum.map(capabilities, &%{&1 | "name" => rename.(&1["name"])})
    end)
    |> update_in(["offers", "roles"], fn roles -> Enum.map(roles, &role(&1, rename, auditor)) end)
    |> Jason.encode!()
  end

  # The auditor holds what the test says; the clerk keeps its own, renamed.
  defp role(%{"name" => "ledger.auditor"} = role, rename, auditor),
    do: %{role | "name" => rename.(role["name"]), "capabilities" => auditor}

  defp role(role, rename, _auditor),
    do: %{
      role
      | "name" => rename.(role["name"]),
        "capabilities" => Enum.map(role["capabilities"], rename)
    }
end
