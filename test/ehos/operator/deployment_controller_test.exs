defmodule Ehos.Operator.DeploymentControllerTest do
  # D-54, D-55: the operator provisions a deployment's data binding, in order, reports each step,
  # and removes what it made in the environment when the deployment goes, keeping the data.
  #
  # The API is a small in-memory cluster behind Ehos.Operator.KubeMock, so each test states what
  # the cluster holds and reads back what the operator wrote.
  use ExUnit.Case, async: true
  use Bonny.Axn.Test

  import Mox

  alias Ehos.Operator.{Binding, DeploymentController, Environment, KubeMock}

  @moduletag evidence: "D-54"
  @moduletag :capture_log

  @binding %Binding{
    application: "ledger",
    environment: "production",
    resource: "shared",
    schema: "ledger_production"
  }

  setup :verify_on_exit!

  setup do
    {:ok, cluster} = Agent.start_link(fn -> %{} end)
    test = self()

    stub(KubeMock, :get, fn _conn, _api, kind, namespace, name ->
      case Agent.get(cluster, &Map.get(&1, {kind, namespace, name})) do
        nil -> {:error, :not_found}
        object -> {:ok, object}
      end
    end)

    stub(KubeMock, :create, fn _conn, manifest ->
      key = key(manifest)
      send(test, {:wrote, :create, key})

      Agent.get_and_update(cluster, fn state ->
        if Map.has_key?(state, key),
          do: {{:error, :already_exists}, state},
          else: {:ok, Map.put(state, key, stored(manifest))}
      end)
    end)

    stub(KubeMock, :apply, fn _conn, manifest ->
      send(test, {:wrote, :apply, key(manifest)})

      Agent.update(
        cluster,
        &Map.update(&1, key(manifest), stored(manifest), fn old -> Map.merge(old, manifest) end)
      )
    end)

    stub(KubeMock, :merge, fn _conn, object, changes ->
      send(test, {:wrote, :merge, key(object)})

      Agent.get_and_update(cluster, fn state ->
        current = Map.get(state, key(object))

        if current["metadata"]["resourceVersion"] == object["metadata"]["resourceVersion"],
          do: {:ok, Map.put(state, key(object), deep_merge(current, changes))},
          else: {{:error, :conflict}, state}
      end)
    end)

    stub(KubeMock, :delete, fn _conn, _api, kind, namespace, name ->
      send(test, {:wrote, :delete, {kind, namespace, name}})

      Agent.get_and_update(cluster, fn state ->
        if Map.has_key?(state, {kind, namespace, name}),
          do: {:ok, Map.delete(state, {kind, namespace, name})},
          else: {{:error, :not_found}, state}
      end)
    end)

    stub(KubeMock, :put_finalizers, fn _conn, _object, finalizers ->
      send(test, {:finalizers, finalizers})
      :ok
    end)

    put(cluster, Environment.namespace("production"))
    %{cluster: cluster}
  end

  defp key(%{"kind" => kind, "metadata" => metadata}),
    do: {kind, metadata["namespace"], metadata["name"]}

  # The API server keeps stringData as base64 data, and versions every object.
  defp stored(%{"stringData" => string_data} = manifest) do
    data = Map.new(string_data, fn {key, value} -> {key, Base.encode64(value)} end)
    manifest |> Map.delete("stringData") |> Map.put("data", data) |> stored()
  end

  defp stored(manifest),
    do: put_in(manifest, [Access.key("metadata", %{}), "resourceVersion"], "1")

  defp deep_merge(left, right) when is_map(left) and is_map(right),
    do: Map.merge(left, right, fn _key, l, r -> deep_merge(l, r) end)

  defp deep_merge(_left, right), do: right

  defp put(cluster, manifest),
    do: Agent.update(cluster, &Map.put(&1, key(manifest), stored(manifest)))

  defp fetch(cluster, kind, namespace, name),
    do: Agent.get(cluster, &Map.get(&1, {kind, namespace, name}))

  defp update(cluster, kind, namespace, name, fun),
    do: Agent.update(cluster, &Map.update!(&1, {kind, namespace, name}, fun))

  defp deployment(opts \\ []) do
    metadata =
      %{
        "name" => "ledger-production",
        "namespace" => "ehos-system",
        "generation" => 1,
        "resourceVersion" => "3",
        "finalizers" => opts[:finalizers] || [DeploymentController.finalizer()]
      }
      |> then(
        &if(opts[:deleting],
          do: Map.put(&1, "deletionTimestamp", "2026-09-30T10:00:00Z"),
          else: &1
        )
      )

    spec = %{
      "application" => "ledger",
      "environment" => "production",
      "image" => "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
    }

    spec =
      if Keyword.get(opts, :data, true),
        do: Map.put(spec, "data", %{"resource" => "shared", "schema" => "ledger_production"}),
        else: spec

    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => metadata,
      "spec" => spec,
      "status" => %{}
    }
  end

  defp run(action, resource) do
    action
    |> axn(resource: resource, conn: %K8s.Conn{})
    |> DeploymentController.call(DeploymentController.init([]))
  end

  defp data_ready(result),
    do: Enum.find(status(result)["conditions"], &(&1["type"] == "DataReady"))

  defp settings, do: Application.fetch_env!(:ehos, Ehos.Operator)[:environment]

  # What CloudNativePG does once the operator has written the roles and the schema.
  defp applied_by_cloudnativepg(cluster) do
    for role <- ["ledger-production-owner", "ledger-production-app"] do
      update(
        cluster,
        "DatabaseRole",
        "ehos-data",
        role,
        &Map.put(&1, "status", %{"applied" => true})
      )
    end

    update(cluster, "Database", "ehos-data", "shared-apps", fn database ->
      Map.put(database, "status", %{
        "schemas" =>
          for(s <- database["spec"]["schemas"], do: %{"name" => s["name"], "applied" => true})
      })
    end)
  end

  defp job_succeeded(cluster) do
    name = Binding.job_name(@binding, settings())

    update(
      cluster,
      "Job",
      "ehos-env-production",
      name,
      &Map.put(&1, "status", %{"succeeded" => 1})
    )
  end

  describe "a new binding" do
    test "gets its passwords, roles, schema and network rule, then waits for CloudNativePG", %{
      cluster: cluster
    } do
      result = run(:add, deployment())

      assert %{"status" => "False", "reason" => "Provisioning"} = data_ready(result)

      for role <- ["owner", "app"] do
        name = "ehos-role-ledger-production-#{role}"
        data = fetch(cluster, "Secret", "ehos-data", name)
        copy = fetch(cluster, "Secret", "ehos-env-production", name)

        assert data["data"]["password"] == copy["data"]["password"]
        assert fetch(cluster, "DatabaseRole", "ehos-data", "ledger-production-#{role}")
      end

      refute fetch(cluster, "Secret", "ehos-data", "ehos-role-ledger-production-owner")["data"][
               "password"
             ] ==
               fetch(cluster, "Secret", "ehos-data", "ehos-role-ledger-production-app")["data"][
                 "password"
               ]

      assert fetch(cluster, "Database", "ehos-data", "shared-apps")["spec"]["schemas"] == [
               %{"name" => "ledger_production", "owner" => "ledger_production_owner"}
             ]

      assert fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-data-ledger")

      # No grants before the roles and the schema exist.
      refute fetch(cluster, "Job", "ehos-env-production", Binding.job_name(@binding, settings()))
    end

    test "runs the grants Job once CloudNativePG has applied them, and is ready when it succeeds",
         %{
           cluster: cluster
         } do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)

      assert %{"status" => "False", "reason" => "Granting"} =
               data_ready(run(:reconcile, deployment()))

      assert fetch(cluster, "Job", "ehos-env-production", Binding.job_name(@binding, settings()))

      job_succeeded(cluster)

      assert %{"status" => "True", "reason" => "Provisioned"} =
               data_ready(run(:reconcile, deployment()))
    end

    test "says so when the grants Job failed", %{cluster: cluster} do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)
      run(:reconcile, deployment())

      update(
        cluster,
        "Job",
        "ehos-env-production",
        Binding.job_name(@binding, settings()),
        fn job ->
          Map.put(job, "status", %{"conditions" => [%{"type" => "Failed", "status" => "True"}]})
        end
      )

      assert %{"status" => "False", "reason" => "GrantsFailed"} =
               data_ready(run(:reconcile, deployment()))
    end

    test "waits for its environment's namespace", %{cluster: cluster} do
      Agent.update(cluster, &Map.delete(&1, {"Namespace", nil, "ehos-env-production"}))

      assert %{"status" => "False", "reason" => "EnvironmentNotReady"} =
               data_ready(run(:add, deployment()))

      refute fetch(cluster, "Secret", "ehos-data", "ehos-role-ledger-production-owner")
    end

    test "gets the finalizer the first time the operator sees it" do
      run(:add, deployment(finalizers: []))
      assert_received {:finalizers, ["ehos.empowered.house/deployment"]}
    end
  end

  describe "a password" do
    test "is kept while its copy is there, and not written twice", %{cluster: cluster} do
      run(:add, deployment())
      first = fetch(cluster, "Secret", "ehos-env-production", "ehos-role-ledger-production-app")

      run(:reconcile, deployment())

      assert fetch(cluster, "Secret", "ehos-env-production", "ehos-role-ledger-production-app") ==
               first
    end

    # The operator cannot read the Secret in ehos-data: without the copy it knows no password, so
    # a new one replaces both, and CloudNativePG reloads it.
    test "is replaced in both places when its copy is gone", %{cluster: cluster} do
      run(:add, deployment())
      old = fetch(cluster, "Secret", "ehos-data", "ehos-role-ledger-production-app")

      Agent.update(
        cluster,
        &Map.delete(&1, {"Secret", "ehos-env-production", "ehos-role-ledger-production-app"})
      )

      run(:reconcile, deployment())

      data = fetch(cluster, "Secret", "ehos-data", "ehos-role-ledger-production-app")
      copy = fetch(cluster, "Secret", "ehos-env-production", "ehos-role-ledger-production-app")

      refute data["data"]["password"] == old["data"]["password"]
      assert data["data"]["password"] == copy["data"]["password"]
    end
  end

  describe "the schema" do
    test "is added to the schemas other bindings put there, which stay", %{cluster: cluster} do
      other = %{"name" => "payroll_production", "owner" => "payroll_production_owner"}
      put(cluster, Binding.database("shared", [other]))

      run(:add, deployment())

      assert fetch(cluster, "Database", "ehos-data", "shared-apps")["spec"]["schemas"] == [
               other,
               %{"name" => "ledger_production", "owner" => "ledger_production_owner"}
             ]
    end

    test "is refused when another role owns a schema of that name", %{cluster: cluster} do
      taken = %{"name" => "ledger_production", "owner" => "payroll_production_owner"}
      put(cluster, Binding.database("shared", [taken]))

      assert %{"status" => "False", "reason" => "SchemaTaken"} =
               data_ready(run(:add, deployment()))
    end
  end

  test "a deployment that needs no database is ready, and gets nothing", %{cluster: cluster} do
    assert %{"status" => "True", "reason" => "NoDatabase"} =
             data_ready(run(:add, deployment(data: false)))

    refute fetch(cluster, "Secret", "ehos-data", "ehos-role-ledger-production-owner")
  end

  describe "a deleted deployment" do
    test "loses what the operator made in the environment, keeps its data, and is let go", %{
      cluster: cluster
    } do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)
      run(:reconcile, deployment())

      run(:modify, deployment(deleting: true))

      assert_received {:finalizers, []}

      for name <- ["ehos-role-ledger-production-owner", "ehos-role-ledger-production-app"] do
        refute fetch(cluster, "Secret", "ehos-env-production", name)
        assert fetch(cluster, "Secret", "ehos-data", name)
      end

      refute fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-data-ledger")
      refute fetch(cluster, "Job", "ehos-env-production", Binding.job_name(@binding, settings()))
      assert fetch(cluster, "DatabaseRole", "ehos-data", "ledger-production-owner")
      assert fetch(cluster, "Database", "ehos-data", "shared-apps")["spec"]["schemas"] != []
    end
  end
end
