defmodule Ehos.Operator.SessionsRoleTest do
  # D-171: the managing role ehos_sessions, which 0.24.0 to 0.28.0 made, is disarmed on every
  # instance, and dropped once every binding there has run the grants that take back what it holds.
  #
  # The API is a small in-memory cluster behind Ehos.Operator.KubeMock: each test says what it
  # holds, and reads back what the operator wrote.
  use ExUnit.Case, async: true

  import Hammox

  alias Bonny.Axn.Test, as: AxnTest
  alias Ehos.Operator.{Binding, InstanceController, KubeMock, SessionsRole}

  @moduletag evidence: "D-171"
  @moduletag :capture_log

  @uid "5e55105e-0000-4000-8000-000000000000"
  @dropped "ehos.empowered.house/sessions-role-dropped"
  @waits "ehos.empowered.house/sessions-role-waits"

  setup :verify_on_exit!
  setup {Ehos.SettingsStubs, :real}

  setup do
    {:ok, cluster} = Agent.start_link(fn -> %{} end)
    mock_cluster(cluster, self())
    %{cluster: cluster}
  end

  defp instance(uid \\ @uid),
    do: %{"metadata" => %{"name" => "shared", "namespace" => "ehos-data", "uid" => uid}}

  defp settings, do: Ehos.OperatorSettings.environment()

  defp disarm(instance \\ instance()),
    do: SessionsRole.disarm(%K8s.Conn{}, instance, settings())

  # What CloudNativePG reports once it has applied the role's object as it is now.
  defp applied(cluster) do
    update(cluster, "DatabaseRole", "shared-ehos-sessions", fn role ->
      Map.put(role, "status", %{
        "applied" => true,
        "observedGeneration" => role["metadata"]["generation"]
      })
    end)
  end

  defp role(cluster), do: fetch(cluster, "DatabaseRole", "shared-ehos-sessions")
  defp database(cluster), do: fetch(cluster, "Database", "shared-apps")
  defp annotations(cluster), do: database(cluster)["metadata"]["annotations"] || %{}

  # As 0.24.0 to 0.28.0 left it: the object let go, or, after a pass that stopped, still there.
  defp step_two_role do
    %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "DatabaseRole",
      "metadata" => %{"name" => "shared-ehos-sessions", "namespace" => "ehos-data"},
      "spec" => %{
        "cluster" => %{"name" => "shared"},
        "name" => "ehos_sessions",
        "login" => true,
        "createrole" => true,
        "inRoles" => ["pg_signal_backend", "pg_use_reserved_connections"],
        "connectionLimit" => 3,
        "databaseRoleReclaimPolicy" => "retain",
        "passwordSecret" => %{"name" => "ehos-sessions-shared"}
      }
    }
  end

  defp bound(name, schema, opts \\ []) do
    binding = %Binding{
      application: name,
      environment: "production",
      resource: Keyword.get(opts, :resource, "shared"),
      schema: schema
    }

    metadata = %{
      "name" => "#{name}-production",
      "namespace" => "ehos-system",
      "labels" => %{"ehos.empowered.house/schema" => schema}
    }

    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" =>
        if(opts[:deleting],
          do: Map.put(metadata, "deletionTimestamp", "2026-11-12T10:00:00Z"),
          else: metadata
        ),
      "spec" => %{
        "application" => name,
        "environment" => "production",
        "data" => %{"resource" => binding.resource, "schema" => schema}
      },
      "status" => %{
        "grantsJob" =>
          if(opts[:granted],
            do: Binding.job_name(binding, settings(), @uid),
            else: "ehos-grants-old"
          )
      }
    }
  end

  defp with_schemas(cluster, schemas),
    do:
      put(
        cluster,
        Binding.database(
          "shared",
          for(s <- schemas, do: %{"name" => s, "owner" => s <> "_owner"})
        )
      )

  describe "an instance no binding reached" do
    test "gets an apps Database to hold its mark, and its role written disarmed", %{
      cluster: cluster
    } do
      assert disarm() == {:waits, "the operator's next pass, which reads shared-apps"}
      assert database(cluster)["spec"]["schemas"] == []

      assert disarm() == {:waits, "CloudNativePG to disarm ehos_sessions"}
      assert role(cluster)["spec"] == Binding.sessions_role_disarmed("shared")["spec"]
      assert annotations(cluster)[@waits] == "CloudNativePG to disarm ehos_sessions"
      refute Map.has_key?(annotations(cluster), @dropped)
    end

    test "is marked and its role's object deleted once CloudNativePG has applied it, then done",
         %{cluster: cluster} do
      disarm()
      disarm()
      applied(cluster)

      assert disarm() == {:waits, "CloudNativePG to drop ehos_sessions"}
      assert annotations(cluster)[@dropped] == @uid
      refute role(cluster)

      flush_writes()
      assert disarm() == :dropped
      refute Map.has_key?(annotations(cluster), @waits)

      # Done, a call writes nothing more, the annotation included.
      flush_writes()
      assert disarm() == :dropped
      refute_received {:wrote, _verb, _key}
    end
  end

  describe "an instance where 0.24.0 to 0.28.0 made the role" do
    test "has its object, left as step 2 made it, written disarmed", %{cluster: cluster} do
      with_schemas(cluster, [])
      put(cluster, step_two_role())

      assert disarm() == {:waits, "CloudNativePG to disarm ehos_sessions"}
      assert role(cluster)["spec"] == Binding.sessions_role_disarmed("shared")["spec"]
    end

    test "waits for CloudNativePG to apply the change, and says what it reported", %{
      cluster: cluster
    } do
      with_schemas(cluster, [])
      disarm()

      update(cluster, "DatabaseRole", "shared-ehos-sessions", fn role ->
        Map.put(role, "status", %{"applied" => false, "message" => "connection refused"})
      end)

      assert disarm() ==
               {:waits, "CloudNativePG to disarm ehos_sessions, which says: connection refused"}

      assert role(cluster)
    end

    test "waits for each deployment bound there whose grants Job of this image has not run", %{
      cluster: cluster
    } do
      with_schemas(cluster, ["ehos_ledger_production", "ehos_crm_production"])
      put(cluster, bound("ledger", "ehos_ledger_production"))
      put(cluster, bound("crm", "ehos_crm_production", granted: true))
      disarm()
      applied(cluster)

      assert disarm() ==
               {:waits,
                "the grants Job of ledger-production, which takes back what ehos_sessions " <>
                  "holds on its schema"}

      assert role(cluster)
      refute Map.has_key?(annotations(cluster), @dropped)

      put(cluster, bound("ledger", "ehos_ledger_production", granted: true))
      assert disarm() == {:waits, "CloudNativePG to drop ehos_sessions"}
      refute role(cluster)
    end

    test "waits for no deployment being removed, nor one bound to another instance", %{
      cluster: cluster
    } do
      with_schemas(cluster, ["ehos_ledger_production", "ehos_crm_production"])
      put(cluster, bound("ledger", "ehos_ledger_production", deleting: true))
      put(cluster, bound("crm", "ehos_crm_production", resource: "other"))
      disarm()
      applied(cluster)

      assert disarm() == {:waits, "CloudNativePG to drop ehos_sessions"}
    end

    # A schema kept from a removed deployment holds privileges no Job takes back.
    test "keeps saying why when CloudNativePG cannot drop the role, and writes nothing", %{
      cluster: cluster
    } do
      with_schemas(cluster, [])
      disarm()
      applied(cluster)
      disarm()

      put(
        cluster,
        Binding.sessions_role_disarmed("shared")
        |> put_in(["metadata", "deletionTimestamp"], "2026-11-12T10:00:00Z")
        |> put_in(["status"], %{
          "applied" => false,
          "message" =>
            "role \"ehos_sessions\" cannot be dropped because some objects depend on it"
        })
      )

      flush_writes()

      assert {:waits,
              "CloudNativePG to drop ehos_sessions, which says: role \"ehos_sessions\" " <>
                "cannot be dropped because some objects depend on it"} = disarm()

      refute_received {:wrote, _verb, {"DatabaseRole", _name}}
      assert annotations(cluster)[@waits] =~ "cannot be dropped"
    end

    test "deletes the object again when a call stopped between the mark and the deletion", %{
      cluster: cluster
    } do
      with_schemas(cluster, [])

      update(
        cluster,
        "Database",
        "shared-apps",
        &put_in(&1, ["metadata", "annotations"], %{@dropped => @uid})
      )

      put(cluster, Binding.sessions_role_disarmed("shared"))

      assert disarm() == {:waits, "CloudNativePG to drop ehos_sessions"}
      refute role(cluster)
    end
  end

  # A Cluster made again, or restored from a backup, has another uid: its role, if the backup
  # holds one, is disarmed again.
  test "disarms again an instance whose mark names an earlier Cluster", %{cluster: cluster} do
    with_schemas(cluster, [])

    update(
      cluster,
      "Database",
      "shared-apps",
      &put_in(&1, ["metadata", "annotations"], %{@dropped => "an-earlier-uid"})
    )

    assert disarm() == {:waits, "CloudNativePG to disarm ehos_sessions"}
    assert role(cluster)
  end

  test "drops nothing without the operator's settings, which name each grants Job", %{
    cluster: cluster
  } do
    with_schemas(cluster, [])
    disarm()
    applied(cluster)

    assert SessionsRole.disarm(%K8s.Conn{}, instance(), nil) ==
             {:waits, "the operator's settings, which name the grants Job each deployment runs"}

    assert role(cluster)
  end

  test "says what failed when the API does not answer", %{cluster: cluster} do
    with_schemas(cluster, [])

    stub(KubeMock, :get, fn
      _conn, _api, "DatabaseRole", _namespace, _name -> {:error, :timeout}
      _conn, _api, kind, _namespace, name -> found(fetch(cluster, kind, name))
    end)

    assert {:error, "reading shared-ehos-sessions: " <> _reason} = disarm()
  end

  # Whatever it wrote would outlive the Cluster, and a later Cluster of that name would find it.
  test "writes nothing for a Cluster being deleted", %{cluster: cluster} do
    deleting = put_in(instance(), ["metadata", "deletionTimestamp"], "2026-11-12T10:00:00Z")

    assert disarm(deleting) == :deleting
    refute_received {:wrote, _verb, _key}
    refute database(cluster)
  end

  test "the instances' controller takes the step for a Cluster added, and at each periodic pass",
       %{cluster: cluster} do
    with_schemas(cluster, [])
    controller(:add)
    assert role(cluster)
    assert fetch(cluster, "DatabaseRole", "shared-ehos-keeper")

    update(cluster, "DatabaseRole", "shared-ehos-sessions", &put_in(&1, ["spec", "login"], true))
    controller(:reconcile)
    assert role(cluster)["spec"]["login"] == false
  end

  # CloudNativePG writes a Cluster's status many times a minute: a change is not a step.
  test "the instances' controller takes no step for a change to a Cluster" do
    flush_writes()
    controller(:modify)
    refute_received {:wrote, _verb, _key}
  end

  defp controller(action) do
    action
    |> AxnTest.axn(resource: instance(), conn: %K8s.Conn{})
    |> InstanceController.call(InstanceController.init([]))
  end

  defp flush_writes do
    receive do
      {:wrote, _verb, _key} -> flush_writes()
    after
      0 -> :ok
    end
  end

  defp fetch(cluster, kind, name), do: Agent.get(cluster, &Map.get(&1, {kind, name}))
  defp found(nil), do: {:error, :not_found}
  defp found(object), do: {:ok, object}

  defp key(%{"kind" => kind, "metadata" => %{"name" => name}}), do: {kind, name}

  defp put(cluster, object) do
    object = update_in(object, ["metadata"], &Map.put_new(&1, "generation", 1))
    Agent.update(cluster, &Map.put(&1, key(object), object))
  end

  defp created(state, manifest) do
    if Map.has_key?(state, key(manifest)),
      do: {{:error, :already_exists}, state},
      else: {:ok, Map.put(state, key(manifest), first(manifest))}
  end

  defp first(manifest), do: put_in(manifest, ["metadata", "generation"], 1)

  defp applied_again(old, manifest) do
    old
    |> Map.put("spec", manifest["spec"])
    |> put_in(["metadata", "generation"], old["metadata"]["generation"] + 1)
  end

  defp annotated(object, changes) do
    annotations =
      Enum.reduce(changes, object["metadata"]["annotations"] || %{}, fn
        {key, nil}, acc -> Map.delete(acc, key)
        {key, value}, acc -> Map.put(acc, key, value)
      end)

    put_in(object, ["metadata", "annotations"], annotations)
  end

  defp update(cluster, kind, name, fun),
    do: Agent.update(cluster, &Map.update!(&1, {kind, name}, fun))

  # The API server as the operator meets it: an apply replaces what the operator wrote, and moves
  # the generation when the spec changes; a merge patch removes a key it gives as nil.
  defp mock_cluster(cluster, test) do
    stub(KubeMock, :get, fn _conn, _api, kind, _namespace, name ->
      found(fetch(cluster, kind, name))
    end)

    stub(KubeMock, :create, fn _conn, manifest ->
      send(test, {:wrote, :create, key(manifest)})

      Agent.get_and_update(cluster, &created(&1, manifest))
    end)

    stub(KubeMock, :apply, fn _conn, manifest ->
      send(test, {:wrote, :apply, key(manifest)})

      Agent.update(cluster, fn state ->
        Map.update(state, key(manifest), first(manifest), &applied_again(&1, manifest))
      end)
    end)

    stub(KubeMock, :merge, fn _conn, object, %{"metadata" => %{"annotations" => changes}} ->
      send(test, {:wrote, :merge, key(object)})

      update(cluster, object["kind"], object["metadata"]["name"], &annotated(&1, changes))
    end)

    stub(KubeMock, :delete, fn _conn, _api, kind, _namespace, name ->
      send(test, {:wrote, :delete, {kind, name}})
      Agent.update(cluster, &Map.delete(&1, {kind, name}))
    end)

    # The keeper's role (Ehos.Operator.KeeperRole), which the instances' controller also writes,
    # lists the sessions' roles by the operator's label.
    stub(KubeMock, :list, fn _conn, _api, kind, _namespace, labels ->
      {:ok,
       cluster
       |> Agent.get(&Map.values/1)
       |> Enum.filter(fn object ->
         object["kind"] == kind and
           Enum.all?(labels, fn {label, value} -> object["metadata"]["labels"][label] == value end)
       end)}
    end)
  end
end
