defmodule Ehos.DeploymentLockTest do
  # Two transactions have to see each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.Unboxed, only: [await_waiting_on_lock: 2, remove_people: 1]
  import Mox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Deployments
  alias Ehos.Deployments.ClusterMock

  @moduletag evidence: "D-52"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :set_mox_global
  setup :verify_on_exit!

  setup do
    name = "locked#{System.unique_integer([:positive])}"
    # Without a database, so that nothing but the application, its versions and its deployments
    # is made.
    first = manifest(name, ["#{name}.flag_entry"])
    grown = manifest(name, ["#{name}.flag_entry", "#{name}.record_entry"])

    {admin, environment, grown_version} =
      Ehos.Unboxed.run(fn ->
        administrator = person_fixture()
        bind_role(administrator, "ehos.administrator")
        admin = Scope.for_person(administrator)
        environment = environment_fixture(%{type: "production"})

        {:ok, version, :created} = Applications.submit_manifest(admin, first)
        {:ok, _} = Applications.activate(admin, version, environment)
        {:ok, grown_version, :created} = Applications.submit_manifest(admin, grown)
        {admin, environment, grown_version}
      end)

    on_exit(fn -> remove(admin, environment, grown_version.application_id) end)

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _deployment -> :ok end)

    %{admin: admin, environment: environment, first: first, grown: grown_version}
  end

  test "a deployment confirmed from a preview waits for an activation, and is then refused as changed",
       c do
    {:ok, preview} =
      Ehos.Unboxed.run(fn -> Deployments.preview(c.admin, c.environment, c.first) end)

    # Another version is activated, and its transaction holds the application's row.
    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, _} = Applications.activate(c.admin, c.grown, c.environment)
      end)

    deploy =
      Task.async(fn ->
        Ehos.Unboxed.run(fn ->
          Deployments.deploy(c.admin, c.environment, @image, c.first, in_force: preview.in_force)
        end)
      end)

    await_waiting_on_lock(deploy, "transactionid")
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
    name = "fresh#{System.unique_integer([:positive])}"
    document = manifest(name, ["#{name}.flag_entry"])

    on_exit(fn ->
      case Ehos.Unboxed.run(fn -> Applications.get_application_by_name(name) end) do
        nil -> :ok
        application -> remove_application(application.id)
      end
    end)

    {:ok, preview} =
      Ehos.Unboxed.run(fn -> Deployments.preview(c.admin, c.environment, document) end)

    assert preview.in_force == nil

    # Someone submits and activates it there meanwhile.
    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, version, :created} = Applications.submit_manifest(c.admin, document)
        {:ok, _} = Applications.activate(c.admin, version, c.environment)
      end)

    deploy =
      Task.async(fn ->
        Ehos.Unboxed.run(fn ->
          Deployments.deploy(c.admin, c.environment, @image, document, in_force: nil)
        end)
      end)

    await_waiting_on_lock(deploy, "transactionid")
    Ehos.Unboxed.commit(holder)

    assert Task.await(deploy) == {:error, :changed}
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

  defp remove_application(application_id) do
    application = Ecto.UUID.dump!(application_id)

    deleted(
      for(
        table <- ~w(audit_events deployments versions_in_force manifest_versions),
        do: {"DELETE FROM #{table} WHERE application_id = $1", [application]}
      ) ++ [{"DELETE FROM applications WHERE id = $1", [application]}]
    )
  end

  # What the setup and the test committed, the audit record's rows among them (see Ehos.Unboxed).
  defp remove(admin, environment, application_id) do
    [application, environment] = Enum.map([application_id, environment.id], &Ecto.UUID.dump!/1)

    deleted([
      {"DELETE FROM audit_events WHERE application_id = $1 OR environment_id = $2",
       [application, environment]},
      {"DELETE FROM deployments WHERE application_id = $1", [application]},
      {"DELETE FROM versions_in_force WHERE application_id = $1", [application]},
      {"DELETE FROM manifest_versions WHERE application_id = $1", [application]},
      {"DELETE FROM applications WHERE id = $1", [application]},
      {"DELETE FROM environments WHERE id = $1", [environment]}
    ])

    remove_people([admin.person.id])
  end

  # The audit record refuses deletion (D-39); the tests connect as a superuser, who can turn
  # triggers off for one transaction, as Ehos.Unboxed.remove_people/1 does.
  defp deleted(statements) do
    Ehos.Unboxed.run(fn ->
      {:ok, :removed} = Repo.transact(fn -> without_triggers(statements) end)
    end)
  end

  defp without_triggers(statements) do
    _ = Repo.query!("SET LOCAL session_replication_role = replica")
    for {statement, params} <- statements, do: Repo.query!(statement, params)
    {:ok, :removed}
  end
end
