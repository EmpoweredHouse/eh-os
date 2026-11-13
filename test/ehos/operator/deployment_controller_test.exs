defmodule Ehos.Operator.DeploymentControllerTest do
  # D-54, D-55: the operator provisions a deployment's data binding, in order, reports each step,
  # and removes what it made in the environment when the deployment goes, keeping the data.
  #
  # The API is a small in-memory cluster behind Ehos.Operator.KubeMock, so each test states what
  # the cluster holds and reads back what the operator wrote.
  use ExUnit.Case, async: true
  use Bonny.Axn.Test

  import Ehos.OpenBao
  import Hammox

  alias Ehos.Cluster.{SecretStoreMock, SessionStoreMock}
  alias Ehos.Cluster.V1Alpha1.EhosDeployment
  alias Ehos.Operator.{Binding, DeploymentController, Environment, KubeMock, Rollout, Workload}

  @moduletag evidence: "D-54"
  @moduletag :capture_log

  @binding %Binding{
    application: "ledger",
    environment: "production",
    resource: "shared",
    schema: "ehos_ledger_production"
  }

  @app_secret "ehos-role-ehos-ledger-production-app"
  # The uid of the environment's namespace, which names its addresses (D-117, #828).
  @namespace_uid "6c1f0e3a-0000-4000-8000-000000000000"
  # D-172: the uid of the EhosEnvironment its namespace was made for.
  @environment_uid "e7a0c2d4-0000-4000-8000-000000000000"
  # A password as the operator makes them, 43 URL-safe characters, written before a pass stopped.
  @stopped String.duplicate("s", 43)

  # The chart's instance's Cluster, which the managing role's mark names (D-150).
  @instance_uid "5e55105e-0000-4000-8000-000000000000"

  setup :verify_on_exit!
  setup {Ehos.SettingsStubs, :real}

  setup do
    # The chart's instance, as CloudNativePG reports it (D-149).
    {:ok, cluster} =
      Agent.start_link(fn ->
        %{{"Cluster", "ehos-data", "shared"} => instance(18)}
      end)

    mock_cluster(cluster, self())

    put(
      cluster,
      put_in(
        Environment.namespace("production", @environment_uid, "production"),
        ["metadata", "uid"],
        @namespace_uid
      )
    )

    %{cluster: cluster, openbao: openbao_sessions()}
  end

  # D-116, D-167: OpenBao's database engine and the operator's kept passwords, as the operator meets
  # them, in memory: each call reaches the test as {:sessions, call, name}, and the agent holds what
  # was kept, connected and written, and which roles' credentials were revoked. `answers` replaces
  # a call's answer, by its name.
  defp openbao_sessions do
    {:ok, openbao} =
      Agent.start_link(fn -> %{kept: %{}, connections: %{}, roles: %{}, revoked: []} end)

    stub_openbao_settings()
    stub_sessions(openbao)
    openbao
  end

  defp stub_sessions(openbao, answers \\ %{}) do
    test = self()

    Hammox.stub(SecretStoreMock, :session, fn ->
      send(test, {:sessions, :session, nil})
      {:ok, Req.new()}
    end)

    answered = fn call, name, default ->
      send(test, {:sessions, call, name})
      if answer = answers[call], do: answer, else: default.()
    end

    Hammox.stub(SessionStoreMock, :keep_password, fn _session, instance, password ->
      answered.(:keep_password, instance, fn -> kept_once(openbao, instance, password) end)
    end)

    Hammox.stub(SessionStoreMock, :kept_password, fn _session, instance ->
      answered.(:kept_password, instance, fn -> kept(openbao, instance) end)
    end)

    Hammox.stub(SessionStoreMock, :connected?, fn _session, instance ->
      answered.(:connected?, instance, fn ->
        {:ok, Agent.get(openbao, &Map.has_key?(&1.connections, instance))}
      end)
    end)

    Hammox.stub(SessionStoreMock, :connect, fn _session, instance, settings ->
      answered.(:connect, instance, fn ->
        Agent.update(openbao, &put_in(&1.connections[instance], json(settings)))
      end)
    end)

    Hammox.stub(SessionStoreMock, :put_role, fn _session, name, role ->
      answered.(:put_role, name, fn ->
        Agent.update(openbao, &put_in(&1.roles[name], json(role)))
      end)
    end)

    Hammox.stub(SessionStoreMock, :delete_role, fn _session, name ->
      answered.(:delete_role, name, fn ->
        Agent.update(openbao, &%{&1 | roles: Map.delete(&1.roles, name)})
      end)
    end)

    Hammox.stub(SessionStoreMock, :revoke, fn _session, name ->
      answered.(:revoke, name, fn ->
        Agent.update(openbao, &%{&1 | revoked: &1.revoked ++ ["database/creds/#{name}/"]})
      end)
    end)
  end

  defp kept(openbao, instance) do
    case Agent.get(openbao, & &1.kept[instance]) do
      nil -> {:error, :not_found}
      password -> {:ok, password}
    end
  end

  # The first password kept for an instance stays, as OpenBao's check-and-set keeps it.
  defp kept_once(openbao, instance, password) do
    Agent.get_and_update(openbao, fn state ->
      kept = Map.get(state.kept, instance, password)
      {{:ok, kept}, put_in(state.kept[instance], kept)}
    end)
  end

  # OpenBao as an installation upgraded before its administrator's step meets the operator: it
  # lets it log in, and refuses it every path of database sessions.
  defp openbao_refusing(openbao) do
    refused = {:error, :refused}

    stub_sessions(
      openbao,
      Map.new(
        [:keep_password, :kept_password, :connected?, :connect, :put_role, :delete_role, :revoke],
        &{&1, refused}
      )
    )
  end

  defp address(host_label), do: Workload.address_name(@namespace_uid, host_label)

  defp key(%{"kind" => kind, "metadata" => metadata}),
    do: {kind, metadata["namespace"], metadata["name"]}

  # The API server keeps stringData as base64 data, and versions every object.
  defp stored(%{"stringData" => string_data} = manifest) do
    data = Map.new(string_data, fn {key, value} -> {key, Base.encode64(value)} end)
    manifest |> Map.delete("stringData") |> Map.put("data", data) |> stored()
  end

  defp stored(manifest) do
    manifest
    |> put_in([Access.key("metadata", %{}), "resourceVersion"], "1")
    |> put_in(["metadata", "generation"], 1)
  end

  defp deep_merge(left, right) when is_map(left) and is_map(right),
    do: Map.merge(left, right, fn _key, l, r -> deep_merge(l, r) end)

  defp deep_merge(_left, right), do: right

  defp instance(version) do
    %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "Cluster",
      "metadata" => %{"name" => "shared", "namespace" => "ehos-data", "uid" => @instance_uid},
      "status" => %{"pgDataImageInfo" => %{"majorVersion" => version}}
    }
  end

  defp put(cluster, manifest),
    do: Agent.update(cluster, &Map.put(&1, key(manifest), stored(manifest)))

  defp fetch(cluster, kind, namespace, name),
    do: Agent.get(cluster, &Map.get(&1, {kind, namespace, name}))

  defp created(state, manifest) do
    if Map.has_key?(state, key(manifest)),
      do: {{:error, :already_exists}, state},
      else: {:ok, Map.put(state, key(manifest), stored(manifest))}
  end

  defp pending?(copy),
    do: get_in(copy, ["metadata", "annotations", "ehos.empowered.house/pending"]) == "true"

  defp merged(cluster, object, changes) do
    Agent.get_and_update(cluster, fn state ->
      current = Map.get(state, key(object))

      if current["metadata"]["resourceVersion"] == object["metadata"]["resourceVersion"],
        do: {:ok, Map.put(state, key(object), deep_merge(current, changes))},
        else: {{:error, :conflict}, state}
    end)
  end

  defp flush_writes do
    receive do
      {:wrote, _verb, _key} -> flush_writes()
    after
      0 -> :ok
    end
  end

  defp listed(cluster, kind, namespace, labels) do
    cluster
    |> Agent.get(& &1)
    |> Enum.filter(fn {{k, ns, _name}, object} ->
      k == kind and ns == namespace and
        Enum.all?(labels, fn {key, value} -> object["metadata"]["labels"][key] == value end)
    end)
    # As the API server lists built-in kinds: the items carry no kind or apiVersion.
    |> Enum.map(fn {_key, object} -> Map.drop(object, ["kind", "apiVersion"]) end)
  end

  defp remove(cluster, kind, namespace, name) do
    Agent.get_and_update(cluster, fn state ->
      if Map.has_key?(state, {kind, namespace, name}),
        do: {:ok, Map.delete(state, {kind, namespace, name})},
        else: {{:error, :not_found}, state}
    end)
  end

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
      "image" => "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64),
      "serves" => [%{"name" => "web", "port" => 4000, "public" => true}],
      "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"}
    }

    spec =
      if Keyword.get(opts, :data, true),
        do:
          Map.put(spec, "data", %{"resource" => "shared", "schema" => "ehos_ledger_production"}),
        else: spec

    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => metadata,
      "spec" => spec,
      "status" => %{}
    }
  end

  # D-69: what the governance plane writes for a manifest that declares sign_in.
  defp signing_in(resource), do: put_in(resource, ["spec", "signIn"], %{"applications" => []})

  defp run(action, resource) do
    action
    |> axn(resource: resource, conn: %K8s.Conn{})
    |> DeploymentController.call(DeploymentController.init([]))
  end

  defp data_ready(result),
    do: Enum.find(status(result)["conditions"], &(&1["type"] == "DataReady"))

  defp settings, do: Ehos.OperatorSettings.environment()

  # What CloudNativePG does once the operator has written the roles and the schema.
  defp applied_by_cloudnativepg(cluster, generation \\ 1) do
    # The managing role's object goes once applied (D-150): a later call finds it gone.
    for role <- [
          "shared-ehos-sessions",
          "ehos-ledger-production-owner",
          "ehos-ledger-production-app"
        ],
        fetch(cluster, "DatabaseRole", "ehos-data", role) do
      update(
        cluster,
        "DatabaseRole",
        "ehos-data",
        role,
        &Map.put(&1, "status", %{"applied" => true, "observedGeneration" => generation})
      )
    end

    update(cluster, "Database", "ehos-data", "shared-apps", fn database ->
      Map.put(database, "status", %{
        "observedGeneration" => generation,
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
        name = "ehos-role-ehos-ledger-production-#{role}"
        data = fetch(cluster, "Secret", "ehos-data", name)
        copy = fetch(cluster, "Secret", "ehos-env-production", name)

        assert data["data"]["password"] == copy["data"]["password"]
        assert fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-#{role}")
      end

      refute fetch(cluster, "Secret", "ehos-data", "ehos-role-ehos-ledger-production-owner")[
               "data"
             ][
               "password"
             ] ==
               fetch(cluster, "Secret", "ehos-data", "ehos-role-ehos-ledger-production-app")[
                 "data"
               ][
                 "password"
               ]

      assert fetch(cluster, "Database", "ehos-data", "shared-apps")["spec"]["schemas"] == [
               %{"name" => "ehos_ledger_production", "owner" => "ehos_ledger_production_owner"}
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

    # D-116, D-150: the instance's managing role, written with the first binding there, its
    # password once; once CloudNativePG has made it, the instance is marked and the object let go,
    # so nothing revokes the memberships it gets in the roles it makes. The grants wait for it.
    test "makes the instance's managing role once, then lets go of its object, before the grants",
         %{cluster: cluster} do
      {key, value} = {Binding.sessions_mark(), @instance_uid}

      marked? = fn ->
        fetch(cluster, "Database", "ehos-data", "shared-apps")["metadata"]["annotations"][key] ==
          value
      end

      run(:add, deployment())

      secret = fetch(cluster, "Secret", "ehos-data", "ehos-sessions-shared")
      assert secret["data"]["username"] == Base.encode64("ehos_sessions")
      assert fetch(cluster, "DatabaseRole", "ehos-data", "shared-ehos-sessions")

      applied_by_cloudnativepg(cluster)

      update(cluster, "DatabaseRole", "ehos-data", "shared-ehos-sessions", fn role ->
        put_in(role, ["status", "applied"], false)
      end)

      assert %{"reason" => "Provisioning"} = data_ready(run(:reconcile, deployment()))
      refute fetch(cluster, "Job", "ehos-env-production", Binding.job_name(@binding, settings()))
      refute marked?.()

      applied_by_cloudnativepg(cluster)
      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, deployment()))
      assert marked?.()
      refute fetch(cluster, "DatabaseRole", "ehos-data", "shared-ehos-sessions")

      # Marked, a pass writes nothing of the managing role's again.
      flush_writes()
      run(:reconcile, deployment())
      refute_received {:wrote, _verb, {"DatabaseRole", "ehos-data", "shared-ehos-sessions"}}
      refute_received {:wrote, _verb, {"Secret", "ehos-data", "ehos-sessions-shared"}}
      assert fetch(cluster, "Secret", "ehos-data", "ehos-sessions-shared") == secret

      # A pass stopped between the mark and the deletion left the object: the next deletes it.
      put(cluster, Binding.sessions_role("shared"))
      run(:reconcile, deployment())
      refute fetch(cluster, "DatabaseRole", "ehos-data", "shared-ehos-sessions")
    end

    # A granted binding runs no grants again, but a mark that is gone, or names a Cluster made
    # before this one, whose role went with it, has the role made again, and let go again.
    test "makes the managing role again for a mark lost or of an earlier instance", %{
      cluster: cluster
    } do
      key = Binding.sessions_mark()
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)
      run(:reconcile, deployment())
      job_succeeded(cluster)
      granted = run(:reconcile, deployment())
      assert %{"reason" => "Provisioned"} = data_ready(granted)
      done = put_in(deployment(), ["status"], %{"grantsJob" => status(granted)["grantsJob"]})

      update(cluster, "Database", "ehos-data", "shared-apps", fn database ->
        put_in(database, ["metadata", "annotations", key], "an-earlier-cluster")
      end)

      run(:reconcile, done)
      assert fetch(cluster, "DatabaseRole", "ehos-data", "shared-ehos-sessions")

      applied_by_cloudnativepg(cluster)
      run(:reconcile, done)
      refute fetch(cluster, "DatabaseRole", "ehos-data", "shared-ehos-sessions")

      assert fetch(cluster, "Database", "ehos-data", "shared-apps")["metadata"]["annotations"][
               key
             ] ==
               @instance_uid
    end

    # D-150: another binding's pass marks the instance and lets go of the object between this
    # pass's write of it and its own check, so this pass finds the mark with the object back.
    test "lets go of an object another pass made again after the mark", %{cluster: cluster} do
      {key, value} = {Binding.sessions_mark(), @instance_uid}
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)
      mock_database_marked_after_two_reads(cluster, %{key => value})

      run(:reconcile, deployment())
      refute fetch(cluster, "DatabaseRole", "ehos-data", "shared-ehos-sessions")
    end

    # D-149: before 16, a role that makes roles may grant itself the server's programs and files,
    # and the applications' roles have no reserved connections to be members of.
    test "writes no role on an instance older than PostgreSQL 16, nor before it says", %{
      cluster: cluster
    } do
      put(cluster, instance(15))

      assert %{"reason" => "InstanceUnsupported", "message" => message} =
               data_ready(run(:add, deployment()))

      assert message =~ "PostgreSQL 15"

      put(cluster, Map.delete(instance(18), "status"))
      assert %{"reason" => "Provisioning"} = data_ready(run(:add, deployment()))

      refute fetch(cluster, "DatabaseRole", "ehos-data", "shared-ehos-sessions")
      refute fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-app")
      refute fetch(cluster, "Secret", "ehos-data", "ehos-sessions-shared")
    end

    # #1073: an upgrade's image names the grants Job anew, so a binding an earlier version granted
    # is granted again, ehos_sessions's privileges and the EXECUTE revoke with it.
    test "runs the grants Job again for a binding an earlier image granted", %{cluster: cluster} do
      earlier =
        put_in(deployment(), ["status"], %{"grantsJob" => "ehos-grants-ledger-0123456789"})

      run(:add, earlier)
      applied_by_cloudnativepg(cluster)

      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, earlier))
      assert fetch(cluster, "Job", "ehos-env-production", Binding.job_name(@binding, settings()))
    end

    # #892: on a node with no CPU to spare, the Job's pod waits until the Job's deadline.
    test "says why when the scheduler cannot place the grants Job's pod", %{cluster: cluster} do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)
      run(:reconcile, deployment())
      grants = Binding.job_name(@binding, settings())
      unschedulable_pod(cluster, grants)

      assert %{"status" => "False", "reason" => "GrantsUnschedulable", "message" => message} =
               data_ready(run(:reconcile, deployment()))

      assert message ==
               "The grants Job #{grants} cannot be scheduled: " <>
                 "0/1 nodes are available: 1 Insufficient cpu."

      # A pod placed, or a pod list the API refuses, is a Job running.
      update(cluster, "Pod", "ehos-env-production", grants <> "-x", &Map.delete(&1, "status"))
      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, deployment()))

      unschedulable_pod(cluster, grants)
      mock_only_pods_unlisted()
      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, deployment()))
    end

    test "reads only the grants Job's own pods, and none once one is ready", %{cluster: cluster} do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)
      run(:reconcile, deployment())
      grants = Binding.job_name(@binding, settings())
      unschedulable_pod(cluster, grants)

      # One of an earlier Job of the same name, being deleted, or under another uid.
      update(cluster, "Pod", "ehos-env-production", grants <> "-x", fn pod ->
        put_in(pod, ["metadata", "deletionTimestamp"], "2026-10-23T08:00:00Z")
      end)

      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, deployment()))

      unschedulable_pod(cluster, grants)

      update(cluster, "Pod", "ehos-env-production", grants <> "-x", fn pod ->
        put_in(pod, ["metadata", "labels", "batch.kubernetes.io/controller-uid"], "earlier")
      end)

      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, deployment()))

      unschedulable_pod(cluster, grants)

      update(
        cluster,
        "Job",
        "ehos-env-production",
        grants,
        &put_in(&1, ["status"], %{"ready" => 1})
      )

      mock_pods_not_listed()
      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, deployment()))
    end

    test "says the deadline, not the logs, when a granted binding's Job ran out of time", %{
      cluster: cluster
    } do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)
      run(:reconcile, deployment())
      grants = Binding.job_name(@binding, settings())

      # Granted before, by the Job of an earlier image.
      earlier =
        put_in(deployment(), ["status"], %{"grantsJob" => "ehos-grants-ledger-0123456789"})

      failed = fn reason ->
        update(cluster, "Job", "ehos-env-production", grants, fn job ->
          Map.put(job, "status", %{
            "conditions" => [%{"type" => "Failed", "status" => "True", "reason" => reason}]
          })
        end)

        data_ready(run(:reconcile, earlier))
      end

      assert %{"reason" => "GrantsFailed", "message" => message} = failed.("DeadlineExceeded")

      assert message =~
               "did not finish within its deadline; its pod may never have been scheduled"

      assert %{"reason" => "GrantsFailed", "message" => message} = failed.("BackoffLimitExceeded")
      assert message =~ "failed; its logs say why"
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

      refute fetch(cluster, "Secret", "ehos-data", "ehos-role-ehos-ledger-production-owner")
    end

    test "gets the finalizer the first time the operator sees it" do
      run(:add, deployment(finalizers: []))
      assert_received {:finalizers, ["ehos.empowered.house/deployment"]}
    end
  end

  describe "a password" do
    test "is kept while its copy is there, and not written twice", %{cluster: cluster} do
      run(:add, deployment())

      first =
        fetch(cluster, "Secret", "ehos-env-production", "ehos-role-ehos-ledger-production-app")

      run(:reconcile, deployment())

      assert fetch(
               cluster,
               "Secret",
               "ehos-env-production",
               "ehos-role-ehos-ledger-production-app"
             ) ==
               first
    end

    # The operator cannot read the Secret in ehos-data: without the copy it knows no password, so
    # a new one replaces both, and CloudNativePG reloads it.
    test "is replaced in both places when its copy is gone", %{cluster: cluster} do
      run(:add, deployment())
      old = fetch(cluster, "Secret", "ehos-data", @app_secret)
      Agent.update(cluster, &Map.delete(&1, {"Secret", "ehos-env-production", @app_secret}))

      run(:reconcile, deployment())

      data = fetch(cluster, "Secret", "ehos-data", @app_secret)
      copy = fetch(cluster, "Secret", "ehos-env-production", @app_secret)

      refute data["data"]["password"] == old["data"]["password"]
      assert data["data"]["password"] == copy["data"]["password"]
      refute pending?(copy)
    end

    # Taken as confirmed, the new copy would be the workload's password while ehos-data, and so the
    # role, kept the old one; a new password each pass instead would rotate a working role.
    test "whose replacement stops in ehos-data stays pending, and the next pass writes that password there",
         %{cluster: cluster} do
      run(:add, deployment())
      old = fetch(cluster, "Secret", "ehos-data", @app_secret)

      for failing <- [:delete, :create, :merge] do
        Agent.update(cluster, &Map.delete(&1, {"Secret", "ehos-env-production", @app_secret}))
        mock_app_secret_failing(cluster, failing)

        assert %{"reason" => "PasswordNotWritten"} = data_ready(run(:reconcile, deployment()))
        copy = fetch(cluster, "Secret", "ehos-env-production", @app_secret)
        assert pending?(copy)

        mock_writes(cluster)
        assert data_ready(run(:reconcile, deployment()))["reason"] != "PasswordNotWritten"

        data = fetch(cluster, "Secret", "ehos-data", @app_secret)
        confirmed = fetch(cluster, "Secret", "ehos-env-production", @app_secret)

        refute pending?(confirmed), "#{failing}: the copy is still pending"
        assert confirmed["data"] == copy["data"], "#{failing}: the copy's password changed"
        assert data["data"]["password"] == copy["data"]["password"], "#{failing}: they differ"
        refute data["data"]["password"] == old["data"]["password"]
      end
    end

    # Another pass, after the copy was deleted between this one's create and its read, made its own:
    # ehos-data is written from the copy there, never from what this pass made.
    test "read back after another pass replaced it writes that pass's password", %{
      cluster: cluster
    } do
      run(:add, deployment())
      Agent.update(cluster, &Map.delete(&1, {"Secret", "ehos-env-production", @app_secret}))
      theirs = Base.encode64(String.duplicate("t", 43))

      mock_copy_replaced_on_create(cluster, theirs)

      run(:reconcile, deployment())

      assert fetch(cluster, "Secret", "ehos-data", @app_secret)["data"]["password"] == theirs

      assert fetch(cluster, "Secret", "ehos-env-production", @app_secret)["data"]["password"] ==
               theirs
    end

    # A pass that stopped after the copy, or a create that timed out but landed, leaves a pending
    # copy whose password ehos-data may not hold.
    test "found pending is written into ehos-data before it is confirmed", %{cluster: cluster} do
      run(:add, deployment())
      old = fetch(cluster, "Secret", "ehos-data", @app_secret)

      update(cluster, "Secret", "ehos-env-production", @app_secret, fn copy ->
        copy
        |> put_in(["data", "password"], Base.encode64(@stopped))
        |> put_in(["metadata", "annotations"], %{"ehos.empowered.house/pending" => "true"})
      end)

      run(:reconcile, deployment())

      data = fetch(cluster, "Secret", "ehos-data", @app_secret)
      refute data == old
      assert data["data"]["password"] == Base.encode64(@stopped)
      refute pending?(fetch(cluster, "Secret", "ehos-env-production", @app_secret))
    end
  end

  describe "the schema" do
    test "is added to the schemas other bindings put there, which stay", %{cluster: cluster} do
      other = %{"name" => "ehos_payroll_production", "owner" => "ehos_payroll_production_owner"}
      put(cluster, Binding.database("shared", [other]))

      run(:add, deployment())

      assert fetch(cluster, "Database", "ehos-data", "shared-apps")["spec"]["schemas"] == [
               other,
               %{"name" => "ehos_ledger_production", "owner" => "ehos_ledger_production_owner"}
             ]
    end

    test "is refused when another role owns a schema of that name", %{cluster: cluster} do
      taken = %{"name" => "ehos_ledger_production", "owner" => "ehos_payroll_production_owner"}
      put(cluster, Binding.database("shared", [taken]))

      assert %{"status" => "False", "reason" => "SchemaTaken"} =
               data_ready(run(:add, deployment()))
    end

    # With the roles' objects there, the check before provisioning passes, and adding the schema
    # is what refuses it.
    test "is refused when another role owns it, once the roles are this binding's", %{
      cluster: cluster
    } do
      run(:add, deployment())
      flush_writes()

      update(cluster, "Database", "ehos-data", "shared-apps", fn database ->
        put_in(database, ["spec", "schemas"], [
          %{"name" => "ehos_ledger_production", "owner" => "ehos_payroll_production_owner"}
        ])
      end)

      assert %{"status" => "False", "reason" => "SchemaTaken"} =
               data_ready(run(:reconcile, deployment()))

      # The roles are applied only past the check before provisioning: the schema step refused it.
      assert_received {:wrote, :apply, {"DatabaseRole", "ehos-data", _name}}
    end

    test "that cannot be read once the roles are this binding's is said so", %{cluster: cluster} do
      run(:add, deployment())
      flush_writes()

      mock_get_of(cluster, "Database", {:error, :timeout})

      assert %{"reason" => "SchemaNotAdded"} = data_ready(run(:reconcile, deployment()))
      assert_received {:wrote, :apply, {"DatabaseRole", "ehos-data", _name}}
    end
  end

  test "a deployment that needs no database is ready, and gets nothing", %{cluster: cluster} do
    assert %{"status" => "True", "reason" => "NoDatabase"} =
             data_ready(run(:add, deployment(data: false)))

    refute fetch(cluster, "Secret", "ehos-data", "ehos-role-ehos-ledger-production-owner")
  end

  describe "people's database sessions (D-116, D-167)" do
    @describetag evidence: "D-167"

    test "keep the managing role's password in OpenBao first, and its Secret holds the one kept",
         %{cluster: cluster, openbao: openbao} do
      run(:add, deployment())

      kept = Agent.get(openbao, & &1.kept["shared"])
      assert is_binary(kept) and byte_size(kept) == 43

      assert fetch(cluster, "Secret", "ehos-data", "ehos-sessions-shared")["data"]["password"] ==
               Base.encode64(kept)
    end

    test "a pass stopped after OpenBao kept the password makes the Secret with that password", %{
      cluster: cluster,
      openbao: openbao
    } do
      Agent.update(openbao, &put_in(&1.kept["shared"], @stopped))

      run(:add, deployment())

      assert Agent.get(openbao, & &1.kept["shared"]) == @stopped

      assert fetch(cluster, "Secret", "ehos-data", "ehos-sessions-shared")["data"]["password"] ==
               Base.encode64(@stopped)
    end

    # An installation upgraded before its administrator gave OpenBao the operator's store: the
    # Secret alone holds the password, as before, and the administrator copies it from there.
    test "a password OpenBao refuses to keep is the Secret's alone, and sessions say so", %{
      cluster: cluster,
      openbao: openbao
    } do
      openbao_refusing(openbao)

      run(:add, deployment())
      secret = fetch(cluster, "Secret", "ehos-data", "ehos-sessions-shared")
      assert byte_size(Base.decode64!(secret["data"]["password"])) == 43
      assert Agent.get(openbao, & &1.kept) == %{}

      applied_by_cloudnativepg(cluster)
      run(:reconcile, deployment())
      job_succeeded(cluster)

      assert %{"status" => "False", "reason" => "SessionsRefused", "message" => message} =
               sessions_ready(run(:reconcile, deployment()))

      assert message =~ "OpenBao refuses the operator"
    end

    test "without OpenBao, no session is offered, and the Secret alone holds the password", %{
      cluster: cluster
    } do
      Hammox.stub(Ehos.Cluster.SecretStoreSettingsMock, :openbao, fn -> nil end)
      stub_openbao_unasked()

      result = granted(cluster)

      assert %{"status" => "False", "reason" => "NoOpenBao"} = sessions_ready(result)
      assert %{"status" => "True"} = ready(result)
      refute Map.has_key?(status(result), "sessions")
      assert fetch(cluster, "Secret", "ehos-data", "ehos-sessions-shared")
    end

    # A policy that lets the operator revoke but no longer remove a role still ends the sessions.
    test "a deleted deployment whose role OpenBao will not remove still has its credentials revoked",
         %{cluster: cluster, openbao: openbao} do
      result = granted(cluster)
      stub_sessions(openbao, %{delete_role: {:error, :refused}})

      run(:modify, deployment(deleting: true) |> with_status(result))

      assert_received {:finalizers, []}

      assert Agent.get(openbao, & &1.revoked) == [
               "database/creds/ehos_ledger_production_read/",
               "database/creds/ehos_ledger_production_write/"
             ]
    end

    test "a deleted deployment whose credentials OpenBao refuses to revoke waits, and says why",
         %{cluster: cluster, openbao: openbao} do
      granted(cluster)
      stub_sessions(openbao, %{revoke: {:error, :refused}})

      run(:modify, deployment(deleting: true))

      refute_received {:finalizers, []}
      assert_received {:status_applied, "ledger-production", status}

      assert %{"reason" => "SessionsNotEnded", "message" => message} =
               Enum.find(status["conditions"], &(&1["type"] == "Removed"))

      assert message =~ "OpenBao refuses the operator to revoke"
    end

    # The same installation removes its deployments as before: the operator wrote no role there.
    test "a deleted deployment whose OpenBao refuses the operator is let go", %{
      cluster: cluster,
      openbao: openbao
    } do
      granted(cluster)
      openbao_refusing(openbao)

      run(:modify, deployment(deleting: true))

      assert_received {:finalizers, []}
    end

    # #1181's port review: an OpenBao that refuses the operator now, though a pass wrote the roles,
    # still holds them and what they issued, after a policy was narrowed.
    test "a deleted deployment whose roles were written waits when OpenBao refuses to end them",
         %{
           cluster: cluster,
           openbao: openbao
         } do
      result = granted(cluster)
      openbao_refusing(openbao)

      run(:modify, deployment(deleting: true) |> with_status(result))

      refute_received {:finalizers, []}
      assert_received {:status_applied, "ledger-production", status}

      assert %{"reason" => "SessionsNotEnded"} =
               Enum.find(status["conditions"], &(&1["type"] == "Removed"))
    end

    test "a deleted deployment whose schema's deployments cannot be listed says its sessions wait",
         %{cluster: cluster} do
      result = granted(cluster)

      stub(KubeMock, :list, fn
        _conn, _api, "EhosDeployment", _ns, _labels -> {:error, :timeout}
        _conn, _api, kind, ns, labels -> {:ok, listed(cluster, kind, ns, labels)}
      end)

      run(:modify, deployment(deleting: true) |> with_status(result))

      refute_received {:finalizers, []}
      assert_received {:status_applied, "ledger-production", status}

      assert %{"reason" => "SessionsNotEnded", "message" => "Listing EhosDeployment" <> _rest} =
               Enum.find(status["conditions"], &(&1["type"] == "Removed"))
    end

    test "a deleted deployment whose schema another deployment names keeps its sessions", %{
      cluster: cluster,
      openbao: openbao
    } do
      result = granted(cluster)

      put(
        cluster,
        deployment()
        |> put_in(["metadata", "name"], "ledger-production-x")
        |> put_in(["metadata", "labels"], %{
          "ehos.empowered.house/schema" => "ehos_ledger_production"
        })
      )

      flush_sessions()

      run(:modify, deployment(deleting: true) |> with_status(result))

      assert_received {:finalizers, []}
      refute_received {:sessions, _call, _name}
      assert Agent.get(openbao, & &1.revoked) == []
    end

    # #1181's review: a failed pass is not tried again at each pass, every 30 seconds, but after a
    # minute, so a step the administrator has not taken costs OpenBao little.
    test "a pass that failed is tried again after a minute, not at the next pass", %{
      cluster: cluster,
      openbao: openbao
    } do
      granted(cluster)
      stub_openbao_unavailable()
      failed = run(:reconcile, deployment())

      assert %{"status" => "False", "reason" => "SessionsUnavailable"} = sessions_ready(failed)
      assert is_binary(status(failed)["sessions"]["failed"])

      stub_openbao_unasked()
      run(:reconcile, with_status(deployment(), failed))

      stub_sessions(openbao)
      a_minute_ago = put_in(status(failed), ["sessions", "failed"], "2026-01-01T00:00:00Z")
      again = run(:reconcile, put_in(deployment(), ["status"], a_minute_ago))

      assert %{"status" => "True"} = sessions_ready(again)
      refute Map.has_key?(status(again)["sessions"], "failed")
    end

    # #1181's review: a change to what the connection is written from reaches an installation
    # whose OpenBao holds one already.
    test "a changed digest writes the connection again, though OpenBao holds one", %{
      cluster: cluster,
      openbao: openbao
    } do
      result = granted(cluster)
      Agent.update(openbao, &put_in(&1.connections["shared"]["max_open_connections"], 9))
      flush_sessions()

      changed = put_in(status(result), ["sessions", "roles"], "an-earlier-digest")
      run(:reconcile, put_in(deployment(), ["status"], changed))

      assert_received {:sessions, :connect, "shared"}
      assert Agent.get(openbao, & &1.connections["shared"]["max_open_connections"]) == 2
    end

    test "a connection OpenBao refuses to make with the kept password says to copy the Secret's",
         %{cluster: cluster, openbao: openbao} do
      result = granted(cluster)
      Agent.update(openbao, &%{&1 | connections: %{}})
      stub_sessions(openbao, %{connect: {:error, :not_connected}})

      result = run(:reconcile, deployment() |> with_status(result) |> checked_long_ago())

      assert %{"status" => "False", "reason" => "NotConnected", "message" => message} =
               sessions_ready(result)

      assert message =~ "ehos-sessions-shared"
    end

    test "the managing role waits while OpenBao does not answer, and its Secret is not made", %{
      cluster: cluster
    } do
      stub_openbao_unavailable()

      assert %{"status" => "False", "reason" => "SessionsUnavailable"} =
               data_ready(run(:add, deployment()))

      refute fetch(cluster, "Secret", "ehos-data", "ehos-sessions-shared")
      refute fetch(cluster, "DatabaseRole", "ehos-data", "shared-ehos-sessions")
    end

    test "once the data is in place, OpenBao connects with the kept password and holds both roles",
         %{cluster: cluster, openbao: openbao} do
      result = granted(cluster)

      assert %{"status" => "True", "reason" => "Offered"} = sessions_ready(result)
      state = Agent.get(openbao, & &1)

      assert state.connections["shared"] ==
               "shared" |> Binding.sessions_connection(state.kept["shared"]) |> json()

      for level <- [:read, :write] do
        name = Binding.session_role_name(@binding, level)

        assert state.roles[name] ==
                 json(Binding.session_role(@binding, level, settings().data_session_max_ttl))
      end
    end

    test "a later pass asks OpenBao nothing for ten minutes, unless the roles changed", %{
      cluster: cluster
    } do
      result = granted(cluster)
      flush_sessions()

      run(:reconcile, with_status(deployment(), result))
      refute_received {:sessions, _call, _name}

      changed = put_in(status(result), ["sessions", "roles"], "an-earlier-digest")
      run(:reconcile, put_in(deployment(), ["status"], changed))
      assert_received {:sessions, :put_role, "ehos_ledger_production_read"}
    end

    # #1181's port review: a time ahead of the operator's clock, from a clock that ran ahead or a
    # patched status, held every check back until it came.
    test "a check recorded in the future is made again", %{cluster: cluster} do
      result = granted(cluster)
      flush_sessions()

      ahead = put_in(status(result), ["sessions", "checked"], "2999-01-01T00:00:00Z")
      run(:reconcile, put_in(deployment(), ["status"], ahead))

      assert_received {:sessions, :session, nil}
    end

    test "a connection OpenBao lost is written again from the kept password", %{
      cluster: cluster,
      openbao: openbao
    } do
      result = granted(cluster)
      kept = Agent.get(openbao, & &1.kept["shared"])
      Agent.update(openbao, &%{&1 | connections: %{}})

      result = run(:reconcile, deployment() |> with_status(result) |> checked_long_ago())

      assert %{"status" => "True"} = sessions_ready(result)
      assert Agent.get(openbao, & &1.connections["shared"]["password"]) == kept
    end

    test "without a kept password, sessions are not offered, and the application runs as before",
         %{cluster: cluster, openbao: openbao} do
      result = granted(cluster)
      Agent.update(openbao, &%{&1 | kept: %{}, connections: %{}})

      result = run(:reconcile, deployment() |> with_status(result) |> checked_long_ago())

      assert %{"status" => "False", "reason" => "PasswordNotKept", "message" => message} =
               sessions_ready(result)

      assert message =~ "ehos-sessions-shared"
      assert %{"status" => "True"} = data_ready(result)
      assert %{"status" => "True"} = ready(result)
    end

    test "a deleted deployment's sessions end before anything else goes: roles first, then leases",
         %{cluster: cluster, openbao: openbao} do
      result = granted(cluster)
      flush_sessions()

      run(:modify, deployment(deleting: true) |> with_status(result))

      assert_received {:finalizers, []}
      assert Agent.get(openbao, & &1.roles) == %{}

      assert Agent.get(openbao, & &1.revoked) == [
               "database/creds/ehos_ledger_production_read/",
               "database/creds/ehos_ledger_production_write/"
             ]

      assert {:messages, messages} = Process.info(self(), :messages)

      assert Enum.filter(messages, &match?({:sessions, _call, _name}, &1)) == [
               {:sessions, :session, nil},
               {:sessions, :delete_role, "ehos_ledger_production_read"},
               {:sessions, :revoke, "ehos_ledger_production_read"},
               {:sessions, :delete_role, "ehos_ledger_production_write"},
               {:sessions, :revoke, "ehos_ledger_production_write"}
             ]
    end

    test "a deleted deployment waits while OpenBao does not end its sessions, and says so", %{
      cluster: cluster
    } do
      result = granted(cluster)
      stub_openbao_unavailable()

      run(:modify, deployment(deleting: true) |> with_status(result))

      refute_received {:finalizers, []}
      assert_received {:status_applied, "ledger-production", status}

      assert %{"reason" => "SessionsNotEnded"} =
               Enum.find(status["conditions"], &(&1["type"] == "Removed"))

      assert fetch(cluster, "Deployment", "ehos-env-production", "ledger")
    end
  end

  # #1181's review: the API server prunes what an object's definition does not declare, and the
  # fake cluster here does not, so a status key missing from it would pass every test above.
  describe "the status the operator writes" do
    test "is declared by EhosDeployment's definition, so the API server keeps it", %{
      cluster: cluster
    } do
      granted(cluster)
      result = run(:reconcile, deployment())
      declared = EhosDeployment.manifest().schema.openAPIV3Schema.properties.status

      for {key, value} <- status(result) do
        assert schema = declared.properties[String.to_existing_atom(key)], "status.#{key}"

        if key == "sessions" do
          for nested <- Map.keys(value),
              do:
                assert(
                  schema.properties[String.to_existing_atom(nested)],
                  "status.sessions.#{nested}"
                )
        end
      end

      assert Map.has_key?(status(result), "sessions")
    end
  end

  defp sessions_ready(result),
    do: Enum.find(status(result)["conditions"], &(&1["type"] == "SessionsReady"))

  defp with_status(resource, result), do: put_in(resource, ["status"], status(result))

  defp checked_long_ago(resource),
    do: put_in(resource, ["status", "sessions", "checked"], "2026-01-01T00:00:00Z")

  # As OpenBao receives it: what the operator sent, through JSON.
  defp json(map), do: map |> Jason.encode!() |> Jason.decode!()

  defp flush_sessions do
    receive do
      {:sessions, _call, _name} -> flush_sessions()
    after
      0 -> :ok
    end
  end

  defp ready(result), do: Enum.find(status(result)["conditions"], &(&1["type"] == "Ready"))

  defp granted(cluster, opts \\ []) do
    resource = if opts[:reclaiming], do: reclaiming(deployment()), else: deployment()
    run(:add, resource)
    applied_by_cloudnativepg(cluster)
    run(:reconcile, resource)
    job_succeeded(cluster)
    run(:reconcile, resource)
  end

  # D-143 (#1039): a workload's pods run as its environment's class, read from the EhosEnvironment.
  describe "the PriorityClass" do
    @describetag evidence: "D-143"

    test "follows the environment's type, the Deployment's pods and the grants Job alike", %{
      cluster: cluster
    } do
      for {type, class} <- [{"production", "ehos-production"}, {"ephemeral", "ehos-ephemeral"}] do
        environment_object(cluster, type)
        run(:add, deployment())
        applied_by_cloudnativepg(cluster)
        run(:reconcile, deployment())

        job = fetch(cluster, "Job", "ehos-env-production", Binding.job_name(@binding, settings()))
        assert job["spec"]["template"]["spec"]["priorityClassName"] == class, type

        job_succeeded(cluster)
        run(:reconcile, deployment())

        deployment = fetch(cluster, "Deployment", "ehos-env-production", "ledger")
        assert deployment["spec"]["template"]["spec"]["priorityClassName"] == class, type

        Agent.update(cluster, fn objects ->
          objects
          |> Map.delete({"Deployment", "ehos-env-production", "ledger"})
          |> Map.delete({"Job", "ehos-env-production", Binding.job_name(@binding, settings())})
        end)
      end
    end

    # #1039's review: every deployment now reads the EhosEnvironment, not a seeded one alone.
    test "an EhosEnvironment that cannot be read fails the pass, and writes nothing", %{
      cluster: cluster
    } do
      mock_get_of(cluster, "EhosEnvironment", {:error, :timeout})

      result = ExUnit.CaptureLog.with_log(fn -> run(:add, deployment()) end) |> elem(0)

      assert %{"status" => "False", "reason" => "EnvironmentNotReady"} = ready(result)
      refute fetch(cluster, "Deployment", "ehos-env-production", "ledger")
    end

    test "is none for an environment whose EhosEnvironment is not found", %{cluster: cluster} do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)
      run(:reconcile, deployment())
      job_succeeded(cluster)
      run(:reconcile, deployment())

      deployment = fetch(cluster, "Deployment", "ehos-env-production", "ledger")
      refute Map.has_key?(deployment["spec"]["template"]["spec"], "priorityClassName")
    end
  end

  describe "a seed (D-98)" do
    @describetag evidence: "D-98"

    defp seeded(resource),
      do:
        put_in(resource, ["spec", "seed"], %{"command" => ["/app/bin/seed"], "profile" => "demo"})

    test "is refused where the environment does not say it is ephemeral, and nothing is written",
         %{
           cluster: cluster
         } do
      for type <- ["production", nil, :none] do
        if type != :none, do: environment_object(cluster, type)

        result = run(:add, seeded(deployment()))

        assert %{"status" => "False", "reason" => "SeedRefused", "message" => message} =
                 ready(result),
               inspect(type)

        assert message =~ "only an ephemeral environment is seeded" or message =~ "not found"
        refute fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-owner")
        refute fetch(cluster, "Deployment", "ehos-env-production", "ledger")
        Agent.update(cluster, &Map.delete(&1, {"EhosEnvironment", "ehos-system", "production"}))
      end
    end

    test "runs after the migration in an ephemeral environment, as the schema's owner", %{
      cluster: cluster
    } do
      environment_object(cluster, "ephemeral")
      resource = deployment() |> put_in(["spec", "migrate"], ["/app/bin/migrate"]) |> seeded()

      run(:add, resource)
      applied_by_cloudnativepg(cluster)
      run(:reconcile, resource)
      job_succeeded(cluster)
      result = run(:reconcile, resource)

      assert %{"status" => "True", "reason" => "Applied"} = ready(result)
      deployment = fetch(cluster, "Deployment", "ehos-env-production", "ledger")

      assert [migrate, seed] = deployment["spec"]["template"]["spec"]["initContainers"]
      assert {migrate["name"], seed["name"]} == {"migrate", "seed"}
      assert seed["command"] == ["/app/bin/seed"]
      assert %{"name" => "EHOS_SEED_PROFILE", "value" => "demo"} in seed["env"]

      assert seed["env"] -- [%{"name" => "EHOS_SEED_PROFILE", "value" => "demo"}] ==
               migrate["env"]
    end
  end

  describe "the workload (D-55, D-56)" do
    test "waits for its data: nothing of it is made before the grants have succeeded", %{
      cluster: cluster
    } do
      result = run(:add, deployment())

      assert %{"status" => "False", "reason" => "Provisioning"} = ready(result)
      refute fetch(cluster, "Deployment", "ehos-env-production", "ledger")
      refute fetch(cluster, "Service", "ehos-env-production", "ledger")

      applied_by_cloudnativepg(cluster)
      assert %{"status" => "False", "reason" => "Granting"} = ready(run(:reconcile, deployment()))
      refute fetch(cluster, "Deployment", "ehos-env-production", "ledger")
    end

    test "is applied once its data is in place: its key, Service, route, rule and Deployment", %{
      cluster: cluster
    } do
      result = granted(cluster)

      assert %{"status" => "True", "reason" => "Provisioned"} = data_ready(result)
      assert %{"status" => "True", "reason" => "Applied"} = ready(result)

      assert fetch(cluster, "Secret", "ehos-env-production", "ehos-secret-key-base-ledger")
      assert fetch(cluster, "Service", "ehos-env-production", "ledger")
      assert fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-ingress-ledger")

      # D-117: its address is in ehos-addresses, an external name and a route of one name.
      assert fetch(cluster, "Service", "ehos-addresses", address("ledger"))
      assert fetch(cluster, "Ingress", "ehos-addresses", address("ledger"))
      refute fetch(cluster, "Ingress", "ehos-env-production", "ledger")

      deployment = fetch(cluster, "Deployment", "ehos-env-production", "ledger")
      assert hd(deployment["spec"]["template"]["spec"]["containers"])["image"] =~ "@sha256:"
    end

    test "of a deployment that needs no database is applied at once", %{cluster: cluster} do
      result = run(:add, deployment(data: false))

      assert %{"status" => "True", "reason" => "NoDatabase"} = data_ready(result)
      assert %{"status" => "True", "reason" => "Applied"} = ready(result)
      assert fetch(cluster, "Deployment", "ehos-env-production", "ledger")
    end

    test "of a workload that signs people in has a client key, whose public half the status reports (D-68)",
         %{cluster: cluster} do
      result = run(:add, signing_in(deployment(data: false)))

      secret = fetch(cluster, "Secret", "ehos-env-production", "ehos-sign-in-key-ledger")
      private = secret["data"]["client.jwk"] |> Base.decode64!() |> Jason.decode!()

      assert status(result)["clientKey"] == Map.delete(private, "d")
      assert %{"status" => "True", "reason" => "Applied"} = ready(result)

      # Its pods name the key they start with.
      deployment = fetch(cluster, "Deployment", "ehos-env-production", "ledger")

      assert deployment["spec"]["template"]["metadata"]["annotations"][
               "ehos.empowered.house/client-key"
             ] == private["kid"]
    end

    @tag evidence: "D-81"
    test "of a workload that reads the people has a client key, without signing anyone in",
         %{cluster: cluster} do
      result = run(:add, put_in(deployment(data: false), ["spec", "people"], "read"))

      secret = fetch(cluster, "Secret", "ehos-env-production", "ehos-sign-in-key-ledger")
      private = secret["data"]["client.jwk"] |> Base.decode64!() |> Jason.decode!()
      assert status(result)["clientKey"] == Map.delete(private, "d")

      # A later deployment that no longer asks has no key reported, and its pods mount none.
      result = run(:reconcile, deployment(data: false))
      refute Map.has_key?(status(result), "clientKey")
      workload = fetch(cluster, "Deployment", "ehos-env-production", "ledger")

      refute Enum.any?(
               workload["spec"]["template"]["spec"]["volumes"] || [],
               &(&1["name"] == "sign-in-key")
             )
    end

    test "keeps its client key: a later pass never writes another, and reports the same", %{
      cluster: cluster
    } do
      first = run(:add, signing_in(deployment(data: false)))
      key = fetch(cluster, "Secret", "ehos-env-production", "ehos-sign-in-key-ledger")

      flush_writes()
      again = run(:reconcile, signing_in(deployment(data: false)))

      assert fetch(cluster, "Secret", "ehos-env-production", "ehos-sign-in-key-ledger") == key
      refute_received {:wrote, :create, {"Secret", _namespace, "ehos-sign-in-key-ledger"}}
      assert status(again)["clientKey"] == status(first)["clientKey"]
    end

    test "of a workload whose spec does not sign people in has no client key, a public web or not",
         %{cluster: cluster} do
      # D-69: a public web is not a declaration, and a private one even less.
      private = [%{"name" => "web", "port" => 4000, "public" => false}]

      for resource <- [
            deployment(data: false),
            put_in(deployment(data: false), ["spec", "serves"], private)
          ] do
        result = run(:add, resource)

        refute fetch(cluster, "Secret", "ehos-env-production", "ehos-sign-in-key-ledger")
        refute Map.has_key?(status(result), "clientKey")
        assert %{"status" => "True", "reason" => "Applied"} = ready(result)
      end
    end

    test "of a workload whose spec no longer signs people in stops being reported", %{
      cluster: _cluster
    } do
      first = run(:add, signing_in(deployment(data: false)))
      assert status(first)["clientKey"]

      result =
        deployment(data: false)
        |> Map.put("status", status(first))
        |> then(&run(:reconcile, &1))

      refute Map.has_key?(status(result), "clientKey")
    end

    test "that changed is reported, and said so", %{cluster: cluster} do
      first = run(:add, signing_in(deployment(data: false)))
      name = "ehos-sign-in-key-ledger"

      # As if someone deleted the Secret and it was made again: another key.
      remove(cluster, "Secret", "ehos-env-production", name)

      {result, log} =
        ExUnit.CaptureLog.with_log(fn ->
          run(:reconcile, Map.put(signing_in(deployment(data: false)), "status", status(first)))
        end)

      kid = fetch(cluster, "Secret", "ehos-env-production", name)["data"]["client.jwk"]
      kid = kid |> Base.decode64!() |> Jason.decode!() |> Map.fetch!("kid")

      assert %{"kid" => ^kid} = status(result)["clientKey"]
      refute kid == status(first)["clientKey"]["kid"]
      assert log =~ "its client key changed, from kid #{status(first)["clientKey"]["kid"]}"

      # And its pods roll out with it, rather than keep the key they mounted.
      deployment = fetch(cluster, "Deployment", "ehos-env-production", "ledger")

      assert deployment["spec"]["template"]["metadata"]["annotations"][
               "ehos.empowered.house/client-key"
             ] == kid
    end

    test "reports a client key's Secret that is not D-68's key, and never replaces it", %{
      cluster: cluster
    } do
      first = run(:add, signing_in(deployment(data: false)))

      # Its key is immutable: as if someone deleted it and made one of their own by hand.
      secret = fetch(cluster, "Secret", "ehos-env-production", "ehos-sign-in-key-ledger")
      remove(cluster, "Secret", "ehos-env-production", "ehos-sign-in-key-ledger")

      put(
        cluster,
        put_in(secret["data"]["client.jwk"], Base.encode64(~s({"kty":"oct","k":"c2VjcmV0"})))
      )

      flush_writes()

      result =
        run(:reconcile, Map.put(signing_in(deployment(data: false)), "status", status(first)))

      assert %{"status" => "False", "reason" => "SignInKeyInvalid"} = ready(result)
      refute_received {:wrote, _write, {"Secret", _namespace, "ehos-sign-in-key-ledger"}}
      # The key it no longer holds is not reported as the client's.
      refute Map.has_key?(status(result), "clientKey")
    end

    test "keeps its SECRET_KEY_BASE: a later pass never writes another", %{cluster: cluster} do
      run(:add, deployment(data: false))
      key = fetch(cluster, "Secret", "ehos-env-production", "ehos-secret-key-base-ledger")

      flush_writes()
      run(:reconcile, deployment(data: false))

      assert fetch(cluster, "Secret", "ehos-env-production", "ehos-secret-key-base-ledger") == key
      refute_received {:wrote, :create, {"Secret", _namespace, "ehos-secret-key-base-ledger"}}
    end

    test "gives a password's copy made before it held a connection the connection its password makes",
         %{cluster: cluster} do
      granted(cluster)
      name = "ehos-role-ehos-ledger-production-app"

      update(cluster, "Secret", "ehos-env-production", name, fn copy ->
        update_in(copy["data"], &Map.delete(&1, "uri"))
      end)

      run(:reconcile, deployment())

      copy = fetch(cluster, "Secret", "ehos-env-production", name)
      password = Base.decode64!(copy["data"]["password"])

      assert Base.decode64!(copy["data"]["uri"]) == Binding.uri(@binding, :app, password)
    end

    test "loses the Service and route of an entry its spec no longer names, and the rule with the last public one",
         %{cluster: cluster} do
      two = [
        %{"name" => "web", "port" => 4000, "public" => true},
        %{"name" => "admin", "port" => 4002, "public" => true}
      ]

      run(:add, put_in(deployment(data: false), ["spec", "serves"], two))
      assert fetch(cluster, "Ingress", "ehos-addresses", address("ledger-admin"))

      run(:modify, deployment(data: false))

      refute fetch(cluster, "Service", "ehos-env-production", "ledger-admin")
      refute fetch(cluster, "Ingress", "ehos-addresses", address("ledger-admin"))
      refute fetch(cluster, "Service", "ehos-addresses", address("ledger-admin"))
      assert fetch(cluster, "Ingress", "ehos-addresses", address("ledger"))

      private = [%{"name" => "web", "port" => 4000, "public" => false}]
      run(:modify, put_in(deployment(data: false), ["spec", "serves"], private))

      refute fetch(cluster, "Ingress", "ehos-addresses", address("ledger"))
      refute fetch(cluster, "Service", "ehos-addresses", address("ledger"))
      refute fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-ingress-ledger")
      assert fetch(cluster, "Service", "ehos-env-production", "ledger")
    end

    test "of a spec the operator makes nothing from is refused, and nothing is written", %{
      cluster: cluster
    } do
      invalid =
        put_in(deployment(data: false), ["spec", "image"], "ghcr.io/empoweredhouse/ledger:1")

      result = run(:add, invalid)

      assert %{"status" => "False", "reason" => "InvalidSpec"} = ready(result)
      assert %{"status" => "False", "reason" => "InvalidSpec"} = data_ready(result)
      refute fetch(cluster, "Deployment", "ehos-env-production", "ledger")
    end

    test "refuses an entry's name another application holds there, and leaves its objects alone",
         %{
           cluster: cluster
         } do
      # ledger's entry api and ledger-api's web are both ledger-api.
      theirs = %{
        "apiVersion" => "v1",
        "kind" => "Service",
        "metadata" => %{
          "name" => "ledger-api",
          "namespace" => "ehos-env-production",
          "labels" => Binding.labels(%{application: "ledger-api", environment: "production"})
        },
        "spec" => %{"selector" => %{"theirs" => "true"}}
      }

      put(cluster, theirs)

      serves = [
        %{"name" => "web", "port" => 4000, "public" => true},
        %{"name" => "api", "port" => 4002, "public" => false}
      ]

      result = run(:add, put_in(deployment(data: false), ["spec", "serves"], serves))

      assert %{"status" => "False", "reason" => "NameTaken", "message" => message} = ready(result)
      assert message =~ "ledger-api's"

      assert fetch(cluster, "Service", "ehos-env-production", "ledger-api")["spec"] ==
               theirs["spec"]

      refute fetch(cluster, "Deployment", "ehos-env-production", "ledger")

      # Deleting ledger removes its own entries, and not the one of the same name that is ledger-api's.
      run(:modify, put_in(deployment(data: false, deleting: true), ["spec", "serves"], serves))

      assert_received {:finalizers, []}
      assert fetch(cluster, "Service", "ehos-env-production", "ledger-api")
    end

    # D-117, #828: an earlier version's route in the environment's namespace, and its certificate.
    defp earlier_route(cluster, name) do
      put(cluster, %{
        "apiVersion" => "networking.k8s.io/v1",
        "kind" => "Ingress",
        "metadata" => %{
          "name" => name,
          "namespace" => "ehos-env-production",
          "labels" => Binding.labels(%{application: "ledger", environment: "production"})
        }
      })

      put(cluster, %{
        "kind" => "Secret",
        "metadata" => %{"name" => "ehos-tls-#{name}", "namespace" => "ehos-env-production"}
      })
    end

    test "moves a route an earlier version made in the environment, with its certificate, and drops one for an entry gone",
         %{cluster: cluster} do
      earlier_route(cluster, "ledger")
      earlier_route(cluster, "ledger-admin")

      run(:add, deployment(data: false))

      assert fetch(cluster, "Ingress", "ehos-addresses", address("ledger"))

      for name <- ["ledger", "ledger-admin"] do
        refute fetch(cluster, "Ingress", "ehos-env-production", name)
        refute fetch(cluster, "Secret", "ehos-env-production", "ehos-tls-#{name}")
      end
    end

    test "loses its addresses when it goes, and none of another application's", %{
      cluster: cluster
    } do
      run(:add, deployment(data: false))

      theirs = %{
        "apiVersion" => "v1",
        "kind" => "Service",
        "metadata" => %{
          "name" => address("journal"),
          "namespace" => "ehos-addresses",
          "labels" => Binding.labels(%{application: "journal", environment: "production"})
        }
      }

      put(cluster, theirs)

      run(:modify, deployment(data: false, deleting: true))
      refute fetch(cluster, "Ingress", "ehos-addresses", address("ledger"))
      refute fetch(cluster, "Service", "ehos-addresses", address("ledger"))
      assert fetch(cluster, "Service", "ehos-addresses", address("journal"))
    end

    test "loses an address an environment of the same name made before this one", %{
      cluster: cluster
    } do
      predecessor = Workload.address_name("9d2e1f4b-0000-4000-8000-000000000000", "ledger")

      put(cluster, %{
        "apiVersion" => "v1",
        "kind" => "Service",
        "metadata" => %{
          "name" => predecessor,
          "namespace" => "ehos-addresses",
          "labels" => Binding.labels(%{application: "ledger", environment: "production"})
        }
      })

      run(:add, deployment(data: false))

      refute fetch(cluster, "Service", "ehos-addresses", predecessor)
      assert fetch(cluster, "Service", "ehos-addresses", address("ledger"))
    end

    test "loses a dropped entry even when a later step of the pass fails", %{cluster: cluster} do
      two = [
        %{"name" => "web", "port" => 4000, "public" => true},
        %{"name" => "admin", "port" => 4002, "public" => true}
      ]

      run(:add, put_in(deployment(data: false), ["spec", "serves"], two))

      mock_apply_of("Deployment", {:error, :timeout})

      assert %{"reason" => "DeploymentNotApplied"} = ready(run(:modify, deployment(data: false)))
      refute fetch(cluster, "Ingress", "ehos-addresses", address("ledger-admin"))
      refute fetch(cluster, "Service", "ehos-env-production", "ledger-admin")
    end

    test "that the API refuses keeps the data's condition and its grants Job in the status", %{
      cluster: cluster
    } do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)
      run(:reconcile, deployment())
      job_succeeded(cluster)

      mock_apply_of("Deployment", {:error, {:invalid, "no"}})

      result = run(:reconcile, deployment())

      assert %{"status" => "True", "reason" => "Provisioned"} = data_ready(result)
      assert %{"status" => "False", "reason" => "DeploymentNotApplied"} = ready(result)
      assert status(result)["grantsJob"] == Binding.job_name(@binding, settings())
    end

    test "that the API refuses stops at its step, and says which", %{cluster: cluster} do
      mock_apply_of("Deployment", {:error, {:invalid, "no"}})

      assert %{"status" => "False", "reason" => "DeploymentNotApplied", "message" => message} =
               ready(run(:add, deployment(data: false)))

      assert message =~ "Deployment ledger"
      refute fetch(cluster, "Deployment", "ehos-env-production", "ledger")
    end
  end

  # D-65: a deployment of `image` at `generation`, with `status` and `serves` given.
  defp generation(generation, image, status \\ %{}, serves \\ nil) do
    resource = deployment(data: false)

    resource
    |> put_in(["metadata", "generation"], generation)
    |> put_in(["spec", "image"], image)
    |> put_in(["spec", "deployment"], "decision-#{generation}")
    |> put_in(["spec", "serves"], serves || resource["spec"]["serves"])
    |> Map.put("status", status)
  end

  @old "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @new "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)

  # What the Deployment's controller reports: `made_from`'s rollout, complete or stalled.
  defp rolled_out(cluster, made_from, how) do
    progressing =
      case how do
        :complete ->
          %{"type" => "Progressing", "status" => "True", "reason" => "NewReplicaSetAvailable"}

        :stalled ->
          %{"type" => "Progressing", "status" => "False", "reason" => "ProgressDeadlineExceeded"}
      end

    ready = if how == :complete, do: 1, else: 0

    update(cluster, "Deployment", "ehos-env-production", "ledger", fn deployment ->
      deployment
      |> put_in(["metadata", "generation"], 4)
      |> put_in(["metadata", "annotations"], %{Rollout.annotation() => made_from})
      |> Map.put("status", %{
        "observedGeneration" => 4,
        "replicas" => 1,
        "updatedReplicas" => ready,
        "availableReplicas" => ready,
        "conditions" => [progressing]
      })
    end)
  end

  defp serving_pod(cluster, image) do
    [_repository, digest] = String.split(image, "@")

    put(cluster, %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{
        "name" => "ledger-1",
        "namespace" => "ehos-env-production",
        "labels" => %{
          "ehos.empowered.house/application" => "ledger",
          "app.kubernetes.io/component" => "workload"
        }
      },
      "spec" => %{"containers" => [%{"name" => "app", "image" => image}]},
      "status" => %{
        "containerStatuses" => [
          %{"name" => "app", "ready" => true, "imageID" => "ghcr.io/x@" <> digest}
        ]
      }
    })
  end

  defp condition_of(result, type),
    do: Enum.find(status(result)["conditions"], &(&1["type"] == type))

  defp applied_image(cluster) do
    deployment = fetch(cluster, "Deployment", "ehos-env-production", "ledger")
    hd(deployment["spec"]["template"]["spec"]["containers"])["image"]
  end

  describe "the rollout (D-53, D-65)" do
    @describetag evidence: "D-65"

    test "is available once every replica runs the spec's digest, which keeps the spec", %{
      cluster: cluster
    } do
      # Read as this pass left it: made from this spec, with nothing rolled out yet.
      first = run(:add, generation(1, @old))
      assert %{"status" => "False", "reason" => "RollingOut"} = condition_of(first, "Available")
      assert %{"status" => "True", "reason" => "Applying"} = condition_of(first, "Progressing")

      rolled_out(cluster, "1", :complete)
      serving_pod(cluster, @old)
      result = run(:reconcile, generation(1, @old, status(first)))

      assert %{"status" => "True", "reason" => "Available"} = condition_of(result, "Available")
      assert status(result)["image"] == "sha256:" <> String.duplicate("a", 64)
      assert status(result)["deployment"] == "decision-1"
      assert status(result)["lastAvailable"] == generation(1, @old)["spec"]
    end

    test "that stalls gets the last available spec back, its whole workload, and keeps it", %{
      cluster: cluster
    } do
      admin = [
        %{"name" => "web", "port" => 4000, "public" => true},
        %{"name" => "admin", "port" => 4002, "public" => false}
      ]

      kept = generation(1, @old, %{}, admin)["spec"]

      run(:add, generation(2, @new, %{"lastAvailable" => kept}))
      assert applied_image(cluster) == @new
      refute fetch(cluster, "Service", "ehos-env-production", "ledger-admin")

      rolled_out(cluster, "2", :stalled)
      result = run(:reconcile, generation(2, @new, %{"lastAvailable" => kept}))

      assert status(result)["stalled"] == 2

      assert %{"status" => "False", "reason" => "ProgressDeadlineExceeded"} =
               condition_of(result, "Progressing")

      assert applied_image(cluster) == @old
      assert fetch(cluster, "Service", "ehos-env-production", "ledger-admin")

      deployment = fetch(cluster, "Deployment", "ehos-env-production", "ledger")

      assert deployment["metadata"]["annotations"][Rollout.annotation()] ==
               "2-restored"

      # Later passes keep the spec put back, and never the stalled generation.
      rolled_out(cluster, "2-restored", :complete)
      serving_pod(cluster, @old)
      again = run(:reconcile, generation(2, @new, status(result)))

      assert applied_image(cluster) == @old
      assert %{"status" => "True", "reason" => "Restored"} = condition_of(again, "Available")

      assert %{"status" => "False", "reason" => "ProgressDeadlineExceeded"} =
               condition_of(again, "Progressing")

      assert status(again)["lastAvailable"] == kept
      assert status(again)["image"] == "sha256:" <> String.duplicate("a", 64)
    end

    # #1552: the namespace's check and the types of the spec and of the one put back come from one
    # read, so from one object.
    test "reads its environment's object once in a pass, a stalled one put back included", %{
      cluster: cluster
    } do
      environment_object(cluster, "production")
      kept = generation(1, @old)["spec"]
      run(:add, generation(2, @new, %{"lastAvailable" => kept}))
      rolled_out(cluster, "2", :stalled)
      test = self()

      stub(KubeMock, :get, fn _conn, _api, kind, namespace, name ->
        if kind == "EhosEnvironment", do: send(test, {:read, name})
        found(fetch(cluster, kind, namespace, name))
      end)

      run(:reconcile, generation(2, @new, %{"lastAvailable" => kept}))

      assert applied_image(cluster) == @old
      assert_received {:read, "production"}
      refute_received {:read, _again}
    end

    test "of a first deployment that stalls is scaled to zero", %{cluster: cluster} do
      run(:add, generation(1, @new))
      rolled_out(cluster, "1", :stalled)
      result = run(:reconcile, generation(1, @new))

      deployment = fetch(cluster, "Deployment", "ehos-env-production", "ledger")
      assert deployment["spec"]["replicas"] == 0

      assert %{"status" => "False", "reason" => "ScaledToZero"} =
               condition_of(result, "Available")

      assert status(result)["stalled"] == 1
    end

    test "of a later decision is tried, whatever stalled before it", %{cluster: cluster} do
      kept = generation(1, @old)["spec"]
      run(:add, generation(2, @new, %{"lastAvailable" => kept}))
      rolled_out(cluster, "2", :stalled)
      stalled = run(:reconcile, generation(2, @new, %{"lastAvailable" => kept}))
      assert applied_image(cluster) == @old

      run(:reconcile, generation(3, @new, status(stalled)))
      assert applied_image(cluster) == @new
    end

    test "whose kept spec the operator would make nothing from is scaled to zero instead", %{
      cluster: cluster
    } do
      kept = Map.put(generation(1, @old)["spec"], "image", "ghcr.io/empoweredhouse/ledger:1")
      run(:add, generation(2, @new, %{"lastAvailable" => kept}))
      rolled_out(cluster, "2", :stalled)
      run(:reconcile, generation(2, @new, %{"lastAvailable" => kept}))

      deployment = fetch(cluster, "Deployment", "ehos-env-production", "ledger")
      assert deployment["spec"]["replicas"] == 0
      assert applied_image(cluster) == @new
    end

    @tag evidence: "D-98"
    test "whose kept spec asks to be seeded where the environment is not ephemeral is scaled to zero",
         %{cluster: cluster} do
      environment_object(cluster, "production")

      # Bound, as the current spec is, so that it would be put back but for its seed.
      bound = fn generation, image, status ->
        generation(generation, image, status)
        |> put_in(["spec", "data"], deployment()["spec"]["data"])
      end

      kept = bound.(1, @old, %{})["spec"] |> Map.put("seed", %{"command" => ["/app/bin/seed"]})
      current = bound.(2, @new, %{"lastAvailable" => kept})

      run(:add, current)
      applied_by_cloudnativepg(cluster)
      run(:reconcile, current)
      job_succeeded(cluster)
      run(:reconcile, current)
      assert applied_image(cluster) == @new

      rolled_out(cluster, "2", :stalled)
      replicas = fetch(cluster, "Deployment", "ehos-env-production", "ledger")["spec"]["replicas"]

      # Where the environment cannot be asked, the pass fails and changes nothing: the next asks.
      mock_get_of(cluster, "EhosEnvironment", {:error, :timeout})

      assert %{"status" => "False", "reason" => "EnvironmentNotReady"} =
               ready(run(:reconcile, current))

      assert fetch(cluster, "Deployment", "ehos-env-production", "ledger")["spec"]["replicas"] ==
               replicas

      mock_get(cluster)

      run(:reconcile, current)

      deployment = fetch(cluster, "Deployment", "ehos-env-production", "ledger")
      assert deployment["spec"]["replicas"] == 0
      assert applied_image(cluster) == @new
    end

    test "whose pods cannot be listed keeps what the last pass reported", %{cluster: cluster} do
      first = run(:add, generation(1, @old))
      rolled_out(cluster, "1", :complete)
      serving_pod(cluster, @old)
      available = run(:reconcile, generation(1, @old, status(first)))

      mock_pods_unlisted(cluster)

      again = run(:reconcile, generation(1, @old, status(available)))

      assert %{"status" => "True", "reason" => "Available"} = condition_of(again, "Available")
      assert status(again)["image"] == status(available)["image"]
    end

    test "a Deployment that cannot be read stops the pass, and says so", %{cluster: cluster} do
      run(:add, generation(1, @old))

      mock_get_of(cluster, "Deployment", {:error, :timeout})

      assert %{"status" => "False", "reason" => "DeploymentNotRead"} =
               ready(run(:reconcile, generation(1, @old)))
    end
  end

  describe "a workload's secrets (D-99)" do
    @describetag evidence: "D-99"

    @smtp "environments/production/ledger/smtp_password"

    # What the governance plane writes for a manifest that declares secrets, resolved.
    defp with_secrets(resource, secrets),
      do: put_in(resource, ["spec", "secrets"], secrets)

    defp smtp(version),
      do: %{"name" => "smtp_password", "path" => @smtp, "version" => version, "pinned" => false}

    # OpenBao as the operator meets it: each version's value is "value-<version>", and every
    # read reaches the test.
    defp mock_read_values do
      test = self()
      Hammox.stub(Ehos.Cluster.SecretStoreMock, :session, fn -> {:ok, Req.new()} end)

      Hammox.stub(Ehos.Cluster.SecretStoreMock, :read, fn _session, path, version ->
        send(test, {:openbao, :read, path, version})
        {:ok, "value-#{version}"}
      end)
    end

    defp secrets_secrets(cluster) do
      listed(cluster, "Secret", "ehos-env-production", %{
        "ehos.empowered.house/application" => "ledger",
        "app.kubernetes.io/component" => "secrets"
      })
    end

    test "are read from OpenBao, the version resolved, into one immutable Secret the workload is given",
         %{cluster: cluster} do
      mock_read_values()
      result = run(:add, with_secrets(deployment(data: false), [smtp(2)]))

      assert %{"status" => "True", "reason" => "Applied"} = ready(result)
      assert_received {:openbao, :read, @smtp, 2}

      assert [secret] = secrets_secrets(cluster)
      assert secret["immutable"] == true
      assert secret["data"] == %{"SMTP_PASSWORD" => Base.encode64("value-2")}
      name = secret["metadata"]["name"]
      assert name =~ ~r/\Aehos-secrets-ledger-[0-9a-f]{16}\z/

      deployment = fetch(cluster, "Deployment", "ehos-env-production", "ledger")
      env = hd(deployment["spec"]["template"]["spec"]["containers"])["env"]

      assert %{
               "name" => "SMTP_PASSWORD",
               "valueFrom" => %{"secretKeyRef" => %{"name" => ^name, "key" => "SMTP_PASSWORD"}}
             } = Enum.find(env, &(&1["name"] == "SMTP_PASSWORD"))

      # A later pass finds it, and asks OpenBao nothing.
      flush_openbao()
      stub_openbao_unasked()

      assert %{"status" => "True"} =
               ready(run(:reconcile, with_secrets(deployment(data: false), [smtp(2)])))
    end

    test "wait while OpenBao does not answer, the workload as it was (FM-29)", %{cluster: cluster} do
      stub_openbao_unavailable()
      result = run(:add, with_secrets(deployment(data: false), [smtp(1)]))

      assert %{"status" => "False", "reason" => "SecretsUnavailable"} = ready(result)
      refute fetch(cluster, "Deployment", "ehos-env-production", "ledger")
      assert secrets_secrets(cluster) == []
    end

    test "are not made of a version OpenBao does not hold", %{cluster: cluster} do
      stub_openbao()

      result = run(:add, with_secrets(deployment(data: false), [smtp(9)]))

      assert %{"status" => "False", "reason" => "SecretNotFound", "message" => message} =
               ready(result)

      assert message =~ "Version 9 of the secret smtp_password"
      assert secrets_secrets(cluster) == []
    end

    test "are only the application's own values, in its environment or a template", %{
      cluster: cluster
    } do
      mock_read_values()

      for path <- [
            "environments/staging/ledger/smtp_password",
            "environments/production/payroll/smtp_password",
            "environments/production/ledger/other",
            "templates/sandbox/payroll/smtp_password",
            "elsewhere/production/ledger/smtp_password"
          ] do
        secret = %{smtp(1) | "path" => path}
        result = run(:add, with_secrets(deployment(data: false), [secret]))
        assert %{"status" => "False", "reason" => "InvalidSpec"} = ready(result), path
      end

      template = %{smtp(1) | "path" => "templates/sandbox/ledger/smtp_password"}

      assert %{"status" => "True"} =
               ready(run(:add, with_secrets(deployment(data: false), [template])))

      refute_received {:openbao, :read, "environments/" <> _path, _version}
      assert [_secret] = secrets_secrets(cluster)
    end

    test "of an earlier version are kept until the spec is the one last available, then removed",
         %{cluster: cluster} do
      mock_read_values()
      first = with_secrets(deployment(data: false), [smtp(1)])
      run(:add, first)
      [old] = Enum.map(secrets_secrets(cluster), & &1["metadata"]["name"])

      # The rotation's deployment, while the first spec is the one last available.
      second =
        first
        |> with_secrets([smtp(2)])
        |> Map.put("status", %{"lastAvailable" => first["spec"]})

      run(:modify, second)
      names = Enum.map(secrets_secrets(cluster), & &1["metadata"]["name"])
      assert old in names and length(names) == 2

      # A third, while the second's pods serve but the status has not said so yet: none goes.
      third =
        second
        |> with_secrets([smtp(3)])
        |> Map.put("status", %{"lastAvailable" => first["spec"]})

      run(:modify, third)
      assert length(secrets_secrets(cluster)) == 3

      # Once the third is the one last available, the others go.
      run(:reconcile, Map.put(third, "status", %{"lastAvailable" => third["spec"]}))
      assert [new] = Enum.map(secrets_secrets(cluster), & &1["metadata"]["name"])
      refute new == old
    end

    test "go with the deployment", %{cluster: cluster} do
      mock_read_values()
      run(:add, with_secrets(deployment(data: false), [smtp(1)]))
      assert [_secret] = secrets_secrets(cluster)

      run(:modify, with_secrets(deployment(data: false, deleting: true), [smtp(1)]))
      assert secrets_secrets(cluster) == []
    end
  end

  defp flush_openbao do
    receive do
      {:openbao, :read, _path, _version} -> flush_openbao()
    after
      0 -> :ok
    end
  end

  describe "a deleted deployment" do
    test "loses what the operator made in the environment, keeps its data, and is let go", %{
      cluster: cluster
    } do
      granted(cluster)
      assert fetch(cluster, "Deployment", "ehos-env-production", "ledger")

      run(:modify, deployment(deleting: true))

      assert_received {:finalizers, []}

      for {kind, name} <- [
            {"Deployment", "ledger"},
            {"Service", "ledger"},
            {"Ingress", "ledger"},
            {"NetworkPolicy", "ehos-ingress-ledger"},
            {"Secret", "ehos-secret-key-base-ledger"},
            {"Secret", "ehos-sign-in-key-ledger"}
          ] do
        refute fetch(cluster, kind, "ehos-env-production", name), "#{kind} #{name} is left"
      end

      for name <- [
            "ehos-role-ehos-ledger-production-owner",
            "ehos-role-ehos-ledger-production-app"
          ] do
        refute fetch(cluster, "Secret", "ehos-env-production", name)
        assert fetch(cluster, "Secret", "ehos-data", name)
      end

      refute fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-data-ledger")
      refute fetch(cluster, "Job", "ehos-env-production", Binding.job_name(@binding, settings()))
      assert fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-owner")
      assert fetch(cluster, "Database", "ehos-data", "shared-apps")["spec"]["schemas"] != []
    end
  end

  # D-100: a deployment whose spec asks its data dropped.
  defp reclaiming(resource), do: put_in(resource, ["spec", "data", "reclaim"], "delete")

  defp environment_object(cluster, type) do
    put(cluster, %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosEnvironment",
      "metadata" => %{
        "name" => "production",
        "namespace" => "ehos-system",
        "uid" => @environment_uid
      },
      "spec" => if(type, do: %{"type" => type}, else: %{})
    })
  end

  # One pass of a deleted deployment that asks its data dropped, and what it logged.
  defp reclaim_pass do
    ExUnit.CaptureLog.capture_log(fn ->
      run(:reconcile, deployment(deleting: true) |> reclaiming())
    end)
  end

  # Nothing of the data has changed, and the finalizer is held.
  defp assert_held(cluster) do
    refute reclaim_job(cluster)
    assert fetch(cluster, "Database", "ehos-data", "shared-apps")["spec"]["schemas"] != []
    refute_received {:finalizers, _}
  end

  # As the Deployment's controller reports once its replicas have gone.
  defp scaled_down(cluster) do
    update(cluster, "Deployment", "ehos-env-production", "ledger", fn deployment ->
      deployment
      |> put_in(["spec", "replicas"], 0)
      |> Map.put("status", %{"observedGeneration" => 1, "replicas" => 0})
    end)
  end

  # A Job's pod, as the scheduler leaves one it has no node for, and the Job's selector, as the
  # API server sets it, by the Job's uid.
  defp unschedulable_pod(cluster, job) do
    selector = %{"batch.kubernetes.io/controller-uid" => "uid-" <> job}

    update(cluster, "Job", "ehos-env-production", job, fn found ->
      found |> put_in(["spec", "selector"], %{"matchLabels" => selector}) |> Map.delete("status")
    end)

    put(cluster, %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{
        "name" => job <> "-x",
        "namespace" => "ehos-env-production",
        "labels" => Map.put(selector, "batch.kubernetes.io/job-name", job)
      },
      "status" => %{
        "phase" => "Pending",
        "conditions" => [
          %{
            "type" => "PodScheduled",
            "status" => "False",
            "reason" => "Unschedulable",
            "message" => "0/1 nodes are available: 1 Insufficient cpu."
          }
        ]
      }
    })
  end

  defp reclaim_job(cluster),
    do: fetch(cluster, "Job", "ehos-env-production", Binding.reclaim_job_name(@binding))

  defp reclaim_job_status(cluster, status) do
    update(
      cluster,
      "Job",
      "ehos-env-production",
      Binding.reclaim_job_name(@binding),
      &Map.put(&1, "status", status)
    )
  end

  describe "a deleted deployment that asks its data dropped (D-100)" do
    @describetag evidence: "D-100"

    test "removes the schema's entry, drops the schema by the reclaim Job as its owner, then the roles and passwords, then goes",
         %{cluster: cluster} do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")
      scaled_down(cluster)

      run(:modify, deployment(deleting: true) |> reclaiming())

      # The entry first, so CloudNativePG does not make the schema again; then the Job; the
      # finalizer held and the roles kept.
      assert fetch(cluster, "Database", "ehos-data", "shared-apps")["spec"]["schemas"] == []
      job = reclaim_job(cluster)
      [container] = job["spec"]["template"]["spec"]["containers"]
      assert container["command"] == ["/app/bin/ehos", "eval", "Ehos.Operator.Reclaim.run()"]
      assert %{"name" => "PGUSER", "value" => "ehos_ledger_production_owner"} in container["env"]
      refute_received {:finalizers, _}
      assert fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-owner")

      # Still running: held.
      run(:reconcile, deployment(deleting: true) |> reclaiming())
      refute_received {:finalizers, _}

      # Each role's object is deleted, and the pass waits until it is gone, as CloudNativePG
      # lets it go once it dropped the role.
      reclaim_job_status(cluster, %{"succeeded" => 1})
      run(:reconcile, deployment(deleting: true) |> reclaiming())
      refute fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-owner")
      assert fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-app")
      refute_received {:finalizers, _}

      run(:reconcile, deployment(deleting: true) |> reclaiming())
      refute_received {:finalizers, _}

      run(:reconcile, deployment(deleting: true) |> reclaiming())
      assert_received {:finalizers, []}

      for role <- ["owner", "app"] do
        refute fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-#{role}")
        refute fetch(cluster, "Secret", "ehos-data", "ehos-role-ehos-ledger-production-#{role}")
      end

      refute fetch(cluster, "Deployment", "ehos-env-production", "ledger")
    end

    # #652: a grants Job still running holds CPU the reclaim Job needs, and grants only on a schema
    # about to go; and what a removal waits for is written to the object, not only logged.
    test "stops the grants Job first, and writes what the removal waits for to the object", %{
      cluster: cluster
    } do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")
      serving_pod(cluster, "ghcr.io/x/ledger@sha256:" <> String.duplicate("a", 64))
      grants = Binding.job_name(@binding, settings())
      assert fetch(cluster, "Job", "ehos-env-production", grants)

      # One an earlier image or pull credential started, under another name.
      put(cluster, %{
        "apiVersion" => "batch/v1",
        "kind" => "Job",
        "metadata" => %{
          "name" => "ehos-grants-ledger-earlier",
          "namespace" => "ehos-env-production",
          "labels" => Binding.labels(@binding)
        }
      })

      reclaim_pass()
      refute fetch(cluster, "Job", "ehos-env-production", grants)
      refute fetch(cluster, "Job", "ehos-env-production", "ehos-grants-ledger-earlier")

      # Written to the object by the pass itself: a removal's pipeline is halted before bonny's
      # own status step.
      assert_received {:status_applied, "ledger-production", status}

      assert %{"status" => "False", "reason" => "Stopping", "message" => message} =
               Enum.find(status["conditions"], &(&1["type"] == "Removed"))

      assert message =~ "is stopping before its data is dropped"
    end

    # #642: on a node with no CPU to spare, a reclaim Job started beside the running workload was
    # never scheduled, and the workload went only after the Job succeeded.
    test "stops the workload first, and starts the reclaim Job only once it has stopped", %{
      cluster: cluster
    } do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")
      serving_pod(cluster, "ghcr.io/x/ledger@sha256:" <> String.duplicate("a", 64))

      # Scaled to none, not deleted: its ReplicaSets make no pod while the schema is dropped.
      assert reclaim_pass() =~ "is stopping before its data is dropped: it is scaled to none"

      assert fetch(cluster, "Deployment", "ehos-env-production", "ledger")["spec"]["replicas"] ==
               0

      assert_held(cluster)

      assert reclaim_pass() =~ "its replicas are going"
      assert_held(cluster)

      scaled_down(cluster)
      assert reclaim_pass() =~ "pods left: ledger-1"
      assert_held(cluster)

      # What the Job needs is still there while it waits.
      assert fetch(
               cluster,
               "Secret",
               "ehos-env-production",
               Binding.secret_name(@binding, :owner)
             )

      assert fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-data-ledger")

      remove(cluster, "Pod", "ehos-env-production", "ledger-1")
      reclaim_pass()

      assert fetch(cluster, "Database", "ehos-data", "shared-apps")["spec"]["schemas"] == []
      assert reclaim_job(cluster)
    end

    test "is not held by a pod that has ended, which runs nothing", %{cluster: cluster} do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")
      scaled_down(cluster)
      serving_pod(cluster, "ghcr.io/x/ledger@sha256:" <> String.duplicate("a", 64))

      update(
        cluster,
        "Pod",
        "ehos-env-production",
        "ledger-1",
        &put_in(&1, ["status", "phase"], "Failed")
      )

      reclaim_pass()
      assert reclaim_job(cluster)
    end

    test "scales to none a Deployment its labels name under another name", %{cluster: cluster} do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")
      scaled_down(cluster)

      older =
        fetch(cluster, "Deployment", "ehos-env-production", "ledger")
        |> put_in(["metadata", "name"], "ledger-old")
        |> put_in(["spec", "replicas"], 1)

      put(cluster, older)

      assert reclaim_pass() =~ "it is scaled to none"

      assert fetch(cluster, "Deployment", "ehos-env-production", "ledger-old")["spec"]["replicas"] ==
               0

      assert_held(cluster)
    end

    test "waits for the pods of a labelled Deployment that selects them otherwise", %{
      cluster: cluster
    } do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")
      scaled_down(cluster)

      other =
        fetch(cluster, "Deployment", "ehos-env-production", "ledger")
        |> put_in(["metadata", "name"], "ledger-other")
        |> put_in(["spec", "selector"], %{"matchLabels" => %{"custom" => "ledger"}})

      put(cluster, other)

      put(cluster, %{
        "apiVersion" => "v1",
        "kind" => "Pod",
        "metadata" => %{
          "name" => "ledger-other-1",
          "namespace" => "ehos-env-production",
          "labels" => %{"custom" => "ledger"}
        }
      })

      assert reclaim_pass() =~ "pods left: ledger-other-1"
      assert_held(cluster)

      # A Job's pod it selects too is not the workload's.
      update(cluster, "Pod", "ehos-env-production", "ledger-other-1", fn pod ->
        put_in(pod, ["metadata", "ownerReferences"], [%{"kind" => "Job", "name" => "a-job"}])
      end)

      reclaim_pass()
      assert reclaim_job(cluster)
    end

    test "holds the data when the workload's Deployment cannot be read", %{cluster: cluster} do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")

      mock_get_of(cluster, "Deployment", {:error, :timeout})

      assert reclaim_pass() =~ "Stopping the workload ledger (Deployment)"
      assert_held(cluster)
    end

    test "holds the data when the workload's pods cannot be listed", %{cluster: cluster} do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")
      scaled_down(cluster)

      mock_pods_unlisted(cluster)

      assert reclaim_pass() =~ "Stopping the workload ledger (Pod)"
      assert_held(cluster)
    end

    test "a role is made dropped with its object before the object goes", %{cluster: cluster} do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")
      scaled_down(cluster)
      mock_merge_reported(self())
      mock_delete_reported(self())

      reclaim_job_status_or_create(cluster)
      run(:reconcile, deployment(deleting: true) |> reclaiming())

      assert_received {:merged, "DatabaseRole",
                       %{"spec" => %{"databaseRoleReclaimPolicy" => "delete"}}}

      assert_received {:deleted, "DatabaseRole", "ehos-ledger-production-owner"}
      refute_received {:finalizers, _}
    end

    test "waits while CloudNativePG drops a role whose object is being deleted", %{
      cluster: cluster
    } do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")
      reclaim_job_status_or_create(cluster)

      update(
        cluster,
        "DatabaseRole",
        "ehos-data",
        "ehos-ledger-production-owner",
        &put_in(&1, ["metadata", "deletionTimestamp"], "2026-10-14T10:00:00Z")
      )

      # The managing role's object went as the binding was granted (D-150).
      flush_writes()
      run(:reconcile, deployment(deleting: true) |> reclaiming())

      refute_received {:finalizers, _}
      refute_received {:wrote, :delete, {"DatabaseRole", _, _}}
      assert fetch(cluster, "Secret", "ehos-data", "ehos-role-ehos-ledger-production-owner")
    end

    test "skips the reclaim Job once both roles' objects are gone", %{cluster: cluster} do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")
      scaled_down(cluster)

      for role <- [:owner, :app],
          do:
            remove(cluster, "DatabaseRole", "ehos-data", Binding.role_object_name(@binding, role))

      run(:reconcile, deployment(deleting: true) |> reclaiming())

      refute reclaim_job(cluster)
      assert_received {:finalizers, []}
      refute fetch(cluster, "Secret", "ehos-data", "ehos-role-ehos-ledger-production-owner")
    end

    for {why, type} <- [{"that is production", "production"}, {"with no type", nil}] do
      test "keeps the data in an environment #{why}, whatever the spec says", %{cluster: cluster} do
        granted(cluster, reclaiming: true)
        environment_object(cluster, unquote(type))

        log =
          ExUnit.CaptureLog.capture_log(fn ->
            run(:modify, deployment(deleting: true) |> reclaiming())
          end)

        assert log =~ "asks its data dropped in an environment that is not ephemeral: it is kept"
        assert_kept(cluster)
      end
    end

    test "keeps the data when its environment is not found", %{cluster: cluster} do
      granted(cluster, reclaiming: true)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          run(:modify, deployment(deleting: true) |> reclaiming())
        end)

      assert log =~ "asks its data dropped in an environment that is not found: it is kept"
      assert_kept(cluster)
    end

    test "keeps the data when the spec does not ask it dropped", %{cluster: cluster} do
      granted(cluster)
      environment_object(cluster, "ephemeral")

      run(:modify, deployment(deleting: true))
      assert_kept(cluster)
    end

    test "keeps a schema another deployment names, and holds the finalizer", %{cluster: cluster} do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")
      scaled_down(cluster)

      # `ehos_<app>_<env>` writes `-` as `_`: app ledger in production-x and app ledger-production
      # in x would both name this schema.
      for {name, deleting?} <- [{"ledger-production-x", false}, {"gone-x", true}] do
        other =
          deployment(deleting: deleting?)
          |> put_in(["metadata", "name"], name)
          |> put_in(["metadata", "labels"], %{
            "ehos.empowered.house/schema" => "ehos_ledger_production"
          })

        put(cluster, other)
      end

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          run(:modify, deployment(deleting: true) |> reclaiming())
        end)

      assert log =~ "The schema ehos_ledger_production is named by another deployment"
      refute_received {:finalizers, _}
      refute reclaim_job(cluster)
      assert fetch(cluster, "Database", "ehos-data", "shared-apps")["spec"]["schemas"] != []

      # Once that one is removed too, this one's data goes.
      remove(cluster, "EhosDeployment", "ehos-system", "ledger-production-x")
      run(:modify, deployment(deleting: true) |> reclaiming())
      assert reclaim_job(cluster)
    end

    test "keeps the data, and holds the finalizer, when the deployments cannot be listed", %{
      cluster: cluster
    } do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")
      mock_every_list({:error, :timeout})

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          run(:modify, deployment(deleting: true) |> reclaiming())
        end)

      assert log =~ "Listing EhosDeployment"
      refute_received {:finalizers, _}
      refute reclaim_job(cluster)
    end

    test "makes each role labelled to be dropped with it", %{cluster: cluster} do
      granted(cluster, reclaiming: true)
      {key, value} = Binding.reclaim_label()

      for role <- [:owner, :app] do
        role =
          fetch(cluster, "DatabaseRole", "ehos-data", Binding.role_object_name(@binding, role))

        assert role["metadata"]["labels"][key] == value
        assert role["spec"]["databaseRoleReclaimPolicy"] == "retain"
      end
    end

    for {why, change} <- [
          {"was not made to be dropped",
           quote(
             do:
               &update_in(&1, ["metadata", "labels"], fn l ->
                 Map.delete(l, "ehos.empowered.house/reclaim")
               end)
           )},
          {"is another binding's",
           quote(
             do:
               &put_in(&1, ["metadata", "labels", "ehos.empowered.house/application"], "ledger-x")
           )}
        ] do
      test "keeps the data, changing nothing, when a role #{why}", %{cluster: cluster} do
        granted(cluster, reclaiming: true)
        environment_object(cluster, "ephemeral")

        update(
          cluster,
          "DatabaseRole",
          "ehos-data",
          "ehos-ledger-production-app",
          unquote(change)
        )

        log =
          ExUnit.CaptureLog.capture_log(fn ->
            run(:modify, deployment(deleting: true) |> reclaiming())
          end)

        assert log =~ "DatabaseRole ehos-ledger-production-app #{unquote(why)}: its data is kept"
        refute_received {:finalizers, _}
        refute reclaim_job(cluster)
        assert fetch(cluster, "Database", "ehos-data", "shared-apps")["spec"]["schemas"] != []
      end
    end

    test "a reclaim Job whose pod cannot be scheduled says why", %{cluster: cluster} do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")
      scaled_down(cluster)
      run(:modify, deployment(deleting: true) |> reclaiming())
      unschedulable_pod(cluster, Binding.reclaim_job_name(@binding))
      # The status the pass before this one wrote.
      assert_received {:status_applied, "ledger-production", _starting}

      assert reclaim_pass() =~
               "cannot be scheduled: 0/1 nodes are available: 1 Insufficient cpu."

      assert_received {:status_applied, "ledger-production", status}

      assert %{"reason" => "ReclaimUnschedulable"} =
               Enum.find(status["conditions"], &(&1["type"] == "Removed"))

      refute_received {:finalizers, _}
    end

    test "a reclaim Job that failed is run again, and the finalizer held", %{cluster: cluster} do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")
      scaled_down(cluster)
      run(:modify, deployment(deleting: true) |> reclaiming())

      reclaim_job_status(cluster, %{
        "conditions" => [%{"type" => "Failed", "status" => "True"}]
      })

      run(:reconcile, deployment(deleting: true) |> reclaiming())

      refute_received {:finalizers, _}
      refute reclaim_job(cluster)
      assert fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-owner")
    end
  end

  defp assert_kept(cluster) do
    assert_received {:finalizers, []}
    refute reclaim_job(cluster)
    assert fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-owner")
    assert fetch(cluster, "Database", "ehos-data", "shared-apps")["spec"]["schemas"] != []
  end

  # The reclaim Job, made and succeeded, as a pass before this one left it.
  defp reclaim_job_status_or_create(cluster) do
    put(cluster, Binding.reclaim_job(@binding, settings()))
    reclaim_job_status(cluster, %{"succeeded" => 1})
  end

  describe "when the API refuses or the cluster holds something else" do
    test "a namespace not the environment's, or being deleted, or unreadable, waits", %{
      cluster: cluster
    } do
      put(cluster, %{"kind" => "Namespace", "metadata" => %{"name" => "ehos-env-production"}})
      assert %{"reason" => "EnvironmentNotReady"} = data_ready(run(:add, deployment()))

      put(
        cluster,
        put_in(
          Environment.namespace("production", @environment_uid, "production"),
          ["metadata", "deletionTimestamp"],
          "now"
        )
      )

      assert %{"reason" => "EnvironmentNotReady", "message" => message} =
               data_ready(run(:add, deployment()))

      assert message =~ "being deleted"

      mock_get_of(cluster, "Namespace", {:error, :timeout})
      assert %{"reason" => "EnvironmentNotReady"} = data_ready(run(:add, deployment()))
    end

    @tag evidence: "D-172"
    test "a namespace an earlier object of its environment's name left, waits", %{
      cluster: cluster
    } do
      put(cluster, %{
        "apiVersion" => "ehos.empowered.house/v1alpha1",
        "kind" => "EhosEnvironment",
        "metadata" => %{
          "name" => "production",
          "namespace" => "ehos-system",
          "uid" => "a-later-uid"
        },
        "spec" => %{"type" => "production"}
      })

      assert %{"reason" => "EnvironmentNotReady", "message" => message} =
               data_ready(run(:add, deployment()))

      assert message == "The namespace ehos-env-production is not the environment's."
      refute fetch(cluster, "Deployment", "ehos-env-production", "ledger")
    end

    # Invalid bytes would fail the request's encoding, whose error carries the request itself.
    test "a password's copy that holds no password, not base64 or not one the operator made is said so",
         %{cluster: cluster} do
      name = "ehos-role-ehos-ledger-production-owner"

      for data <- [
            %{},
            %{"password" => "%%%"},
            %{"password" => Base.encode64(<<0xFF>>)},
            %{"password" => Base.encode64("chosen")}
          ] do
        put(cluster, %{
          "kind" => "Secret",
          "metadata" => %{"name" => name, "namespace" => "ehos-env-production"},
          "data" => data
        })

        Agent.update(cluster, fn state ->
          update_in(state[{"Secret", "ehos-env-production", name}], &Map.put(&1, "data", data))
        end)

        assert %{"reason" => "PasswordNotWritten", "message" => message} =
                 data_ready(run(:add, deployment()))

        refute message =~ "chosen"
      end

      refute_received {:wrote, :create, {"Secret", "ehos-data", ^name}}
    end

    test "a write the API refuses stops at its step, and says which", %{cluster: cluster} do
      mock_every_create({:error, {:forbidden, "denied"}})
      assert %{"reason" => "PasswordNotWritten"} = data_ready(run(:add, deployment()))

      mock_get_of(cluster, "Secret", {:error, :timeout})

      assert %{"reason" => "PasswordNotWritten"} = data_ready(run(:add, deployment()))
    end

    test "a role, a schema or the network rule the API refuses stops there", %{cluster: cluster} do
      mock_every_apply({:error, {:invalid, "no"}})
      assert %{"reason" => "RoleNotApplied"} = data_ready(run(:add, deployment()))

      mock_apply_of("NetworkPolicy", {:error, :timeout})

      put(cluster, Binding.database("shared", []))

      mock_every_merge({:error, :conflict})
      assert %{"reason" => "SchemaNotAdded"} = data_ready(run(:add, deployment()))

      mock_every_merge(:ok)
      assert %{"reason" => "NetworkPolicyNotApplied"} = data_ready(run(:add, deployment()))
    end

    test "a Database that cannot be read or made, or a grants Job that cannot, stops there", %{
      cluster: cluster
    } do
      mock_get_of(cluster, "Database", {:error, :timeout})
      assert %{"reason" => "SchemaNotAdded"} = data_ready(run(:add, deployment()))

      mock_get_of(cluster, "Database", {:error, :not_found})
      mock_create_of(cluster, "Database", {:error, :timeout})

      assert %{"reason" => "SchemaNotAdded"} = data_ready(run(:add, deployment()))
    end

    test "a grants Job that cannot be read or made, or has no status yet, is said so", %{
      cluster: cluster
    } do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)
      name = Binding.job_name(@binding, settings())

      mock_job_not_created()

      assert %{"reason" => "GrantsNotStarted"} = data_ready(run(:reconcile, deployment()))

      put(cluster, %{
        "kind" => "Job",
        "metadata" => %{"name" => name, "namespace" => "ehos-env-production"}
      })

      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, deployment()))
    end

    test "a binding with names the operator would not write is refused" do
      resource = put_in(deployment(), ["spec", "data", "schema"], "Not A Schema")

      assert %{"status" => "False", "reason" => "InvalidBinding"} =
               data_ready(run(:add, resource))
    end

    test "a finalizer that cannot be added is said so" do
      mock_every_put_finalizers({:error, :conflict})

      assert %{"reason" => "FinalizerNotAdded"} =
               data_ready(run(:add, deployment(finalizers: [])))
    end

    test "a deletion whose objects cannot be removed keeps the finalizer, to try again", %{
      cluster: cluster
    } do
      run(:add, deployment())
      mock_every_delete({:error, :timeout})

      run(:modify, deployment(deleting: true))
      refute_received {:finalizers, []}
      assert fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-data-ledger")
    end

    # #73: the grants Job is named after the image, so one an earlier image ran kept its name.
    test "a deletion removes what carries the binding's labels, whatever its name", %{
      cluster: cluster
    } do
      run(:add, deployment())
      labels = Binding.labels(@binding)

      for {kind, name, labels} <- [
            {"Job", "ehos-grants-from-an-earlier-image", labels},
            {"Secret", "ehos-role-named-otherwise", labels},
            {"Secret", "payroll-secret",
             %{labels | "ehos.empowered.house/application" => "payroll"}}
          ] do
        put(cluster, %{
          "kind" => kind,
          "metadata" => %{
            "name" => name,
            "namespace" => "ehos-env-production",
            "labels" => labels
          }
        })
      end

      run(:modify, deployment(deleting: true))

      assert_received {:finalizers, []}
      refute fetch(cluster, "Job", "ehos-env-production", "ehos-grants-from-an-earlier-image")
      refute fetch(cluster, "Secret", "ehos-env-production", "ehos-role-named-otherwise")
      refute fetch(cluster, "Secret", "ehos-env-production", @app_secret)
      refute fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-data-ledger")
      assert fetch(cluster, "Secret", "ehos-env-production", "payroll-secret")
      assert fetch(cluster, "Secret", "ehos-data", @app_secret)
    end

    # A copy or a rule someone relabelled would otherwise outlive the deployment.
    test "takes the certificate of every route it finds by its labels, named in the spec or not",
         %{
           cluster: cluster
         } do
      run(:add, deployment(data: false))

      # Routes an earlier version made in the environment, with their certificates (D-117).
      for name <- ["ledger", "ledger-old"], do: earlier_route(cluster, name)

      run(
        :modify,
        update_in(deployment(data: false, deleting: true), ["spec"], &Map.delete(&1, "health"))
      )

      assert_received {:finalizers, []}
      refute fetch(cluster, "Ingress", "ehos-env-production", "ledger-old")
      refute fetch(cluster, "Secret", "ehos-env-production", "ehos-tls-ledger-old")
      refute fetch(cluster, "Secret", "ehos-env-production", "ehos-tls-ledger")
      refute fetch(cluster, "Ingress", "ehos-addresses", address("ledger"))
    end

    test "of a deployment written before health was required still removes its binding's objects",
         %{cluster: cluster} do
      granted(cluster)

      before =
        update_in(deployment(deleting: true), ["spec"], &Map.drop(&1, ["health", "serves"]))

      run(:modify, before)

      assert_received {:finalizers, []}

      for {kind, name} <- [
            {"Secret", @app_secret},
            {"Secret", "ehos-role-ehos-ledger-production-owner"},
            {"NetworkPolicy", "ehos-data-ledger"},
            {"Deployment", "ledger"},
            {"Service", "ledger"},
            {"Secret", "ehos-secret-key-base-ledger"}
          ] do
        refute fetch(cluster, kind, "ehos-env-production", name), "#{kind} #{name} is left"
      end
    end

    test "a deletion removes what it named, whatever its labels", %{cluster: cluster} do
      granted(cluster)

      named = [
        {"Secret", @app_secret},
        {"Secret", "ehos-role-ehos-ledger-production-owner"},
        {"NetworkPolicy", "ehos-data-ledger"},
        {"Deployment", "ledger"},
        {"Service", "ledger"},
        {"NetworkPolicy", "ehos-ingress-ledger"},
        {"Secret", "ehos-secret-key-base-ledger"}
      ]

      # An address's labels are its own and never change (the chart's policies), so it is found by
      # them; an earlier version's route in the environment is found by its name.
      earlier_route(cluster, "ledger")
      named = named ++ [{"Ingress", "ledger"}, {"Secret", "ehos-tls-ledger"}]

      for {kind, name} <- named do
        update(cluster, kind, "ehos-env-production", name, fn object ->
          put_in(object, ["metadata", "labels"], %{"relabelled" => "true"})
        end)
      end

      run(:modify, deployment(deleting: true))

      assert_received {:finalizers, []}

      for {kind, name} <- named do
        refute fetch(cluster, kind, "ehos-env-production", name), "#{kind} #{name} is left"
      end
    end

    # #1306: a pass that stops between the two leaves no route to a Service that is gone.
    test "a deletion removes an entry's route before its Service", %{cluster: cluster} do
      granted(cluster)
      earlier_route(cluster, "ledger")

      for kind <- ["Ingress", "Service"] do
        update(cluster, kind, "ehos-env-production", "ledger", fn object ->
          put_in(object, ["metadata", "labels"], %{"relabelled" => "true"})
        end)
      end

      _before = entry_deletes("ledger")
      run(:modify, deployment(deleting: true))

      assert_received {:finalizers, []}

      assert Enum.filter(entry_deletes("ledger"), &(&1 in ["Ingress", "Service"])) ==
               ["Ingress", "Service"]
    end

    test "a deletion whose objects cannot be listed keeps the finalizer, and says so" do
      # The deployments naming its schema are listed (its sessions end first, #1181); what it made
      # in the environment is not.
      stub(KubeMock, :list, fn
        _conn, _api, "EhosDeployment", _ns, _labels -> {:ok, []}
        _conn, _api, _kind, _ns, _labels -> {:error, :timeout}
      end)

      log =
        ExUnit.CaptureLog.capture_log(fn -> run(:modify, deployment(deleting: true)) end)

      refute_received {:finalizers, []}
      assert log =~ "Listing Deployment in ehos-env-production"
    end

    test "a deletion already let go is left alone, and a finalizer that will not go is logged" do
      run(:modify, deployment(deleting: true, finalizers: []))
      refute_received {:finalizers, _any}

      mock_every_put_finalizers({:error, :timeout})
      run(:modify, deployment(deleting: true, data: false))
    end
  end

  describe "after the review" do
    test "a status CloudNativePG wrote for an earlier generation is not taken as applied", %{
      cluster: cluster
    } do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster, 0)

      assert %{"reason" => "Provisioning"} = data_ready(run(:reconcile, deployment()))
      refute fetch(cluster, "Job", "ehos-env-production", Binding.job_name(@binding, settings()))
    end

    # CloudNativePG keeps the Database's observed generation while any binding's schema fails.
    test "a Database another binding's schema holds back still lets this binding's through", %{
      cluster: cluster
    } do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)

      update(cluster, "Database", "ehos-data", "shared-apps", fn database ->
        put_in(database, ["status", "observedGeneration"], 0)
      end)

      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, deployment()))
    end

    # D-55: a deployment naming another binding's schema, which the definition refuses, would
    # otherwise replace that binding's password.
    test "roles labelled for another application are left alone", %{cluster: cluster} do
      other =
        put_in(
          Binding.database_role(@binding, :owner, settings()),
          ["metadata", "labels", "ehos.empowered.house/application"],
          "payroll"
        )

      put(cluster, other)

      assert %{"reason" => "RoleTaken"} = data_ready(run(:add, deployment()))
      refute fetch(cluster, "Secret", "ehos-data", "ehos-role-ehos-ledger-production-owner")
    end

    # #73: the owner role's object alone was read, so another binding's runtime role was taken.
    test "a runtime role labelled for another application is left alone", %{cluster: cluster} do
      other =
        put_in(
          Binding.database_role(@binding, :app, settings()),
          ["metadata", "labels", "ehos.empowered.house/application"],
          "payroll"
        )

      put(cluster, other)

      assert %{"reason" => "RoleTaken"} = data_ready(run(:add, deployment()))
      refute fetch(cluster, "Secret", "ehos-data", @app_secret)
    end

    # #73: roles and their data are kept when their objects go (D-54); a binding finding the schema
    # without them would have CloudNativePG take the kept roles over with its passwords.
    test "a schema kept without its roles' objects is refused", %{cluster: cluster} do
      run(:add, deployment())

      for role <- [:owner, :app] do
        Agent.update(
          cluster,
          &Map.delete(&1, {"DatabaseRole", "ehos-data", Binding.role_object_name(@binding, role)})
        )
      end

      Agent.update(cluster, &Map.delete(&1, {"Secret", "ehos-env-production", @app_secret}))
      kept = fetch(cluster, "Secret", "ehos-data", @app_secret)

      assert %{"status" => "False", "reason" => "SchemaLeft"} =
               data_ready(run(:reconcile, deployment()))

      assert fetch(cluster, "Secret", "ehos-data", @app_secret) == kept

      refute fetch(
               cluster,
               "DatabaseRole",
               "ehos-data",
               Binding.role_object_name(@binding, :owner)
             )
    end

    # One role's object is enough to say whose the schema is: the other is applied again.
    test "a binding with one of its roles' objects gone is provisioned again", %{cluster: cluster} do
      run(:add, deployment())
      name = Binding.role_object_name(@binding, :owner)
      Agent.update(cluster, &Map.delete(&1, {"DatabaseRole", "ehos-data", name}))

      assert %{"reason" => "Provisioning"} = data_ready(run(:reconcile, deployment()))
      assert fetch(cluster, "DatabaseRole", "ehos-data", name)
    end

    test "a pass that finds the copy made by another stops before ehos-data", %{cluster: cluster} do
      mock_get(cluster)
      # Another pass writes the copy between this one's read and its create.
      mock_copy_made_by_another(self())

      assert %{"reason" => "PasswordNotWritten"} = data_ready(run(:add, deployment()))
      assert_received {:created, "ehos-env-production"}
      refute_received {:created, "ehos-data"}
      refute_received {:wrote, :delete, {"Secret", "ehos-data", _name}}
    end

    test "once granted, a pass runs no Job again, and puts back a password gone from ehos-data",
         %{cluster: cluster} do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)
      run(:reconcile, deployment())
      job_succeeded(cluster)
      result = run(:reconcile, deployment())

      assert status(result)["grantsJob"] == Binding.job_name(@binding, settings())

      # The Job's TTL deletes it; the status remembers it succeeded.
      Agent.update(
        cluster,
        &Map.delete(&1, {"Job", "ehos-env-production", Binding.job_name(@binding, settings())})
      )

      flush()

      granted =
        put_in(deployment(), ["status"], %{"grantsJob" => Binding.job_name(@binding, settings())})

      Agent.update(
        cluster,
        &Map.delete(&1, {"Secret", "ehos-data", "ehos-role-ehos-ledger-production-app"})
      )

      assert %{"status" => "True", "reason" => "Provisioned"} =
               data_ready(run(:reconcile, granted))

      refute_received {:wrote, :create, {"Job", _namespace, _name}}
      assert fetch(cluster, "Secret", "ehos-data", "ehos-role-ehos-ledger-production-app")
    end

    # An upgrade of EHOS's image makes a new Job for every binding: one that fails must not rotate
    # the passwords a working binding logs in with.
    test "a granted binding's failed Job is kept, with its logs and its passwords", %{
      cluster: cluster
    } do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)
      run(:reconcile, deployment())
      name = Binding.job_name(@binding, settings())

      copy =
        fetch(cluster, "Secret", "ehos-env-production", "ehos-role-ehos-ledger-production-app")

      update(cluster, "Job", "ehos-env-production", name, fn job ->
        Map.put(job, "status", %{"conditions" => [%{"type" => "Failed", "status" => "True"}]})
      end)

      # Granted before, by the Job of an earlier image.
      earlier =
        put_in(deployment(), ["status"], %{"grantsJob" => "ehos-grants-ledger-0123456789"})

      assert %{"reason" => "GrantsFailed", "message" => message} =
               data_ready(run(:reconcile, earlier))

      assert message =~ "once its TTL removes it"
      assert fetch(cluster, "Job", "ehos-env-production", name)

      assert fetch(
               cluster,
               "Secret",
               "ehos-env-production",
               "ehos-role-ehos-ledger-production-app"
             ) ==
               copy
    end

    test "a failed Job is removed with the passwords' copies, so the next pass starts over", %{
      cluster: cluster
    } do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)
      run(:reconcile, deployment())
      name = Binding.job_name(@binding, settings())

      update(cluster, "Job", "ehos-env-production", name, fn job ->
        Map.put(job, "status", %{"conditions" => [%{"type" => "Failed", "status" => "True"}]})
      end)

      assert %{"reason" => "GrantsFailed", "message" => message} =
               data_ready(run(:reconcile, deployment()))

      assert message =~ "It runs again with new passwords"
      refute fetch(cluster, "Job", "ehos-env-production", name)

      refute fetch(
               cluster,
               "Secret",
               "ehos-env-production",
               "ehos-role-ehos-ledger-production-owner"
             )
    end
  end

  defp flush do
    receive do
      _message -> flush()
    after
      0 -> :ok
    end
  end

  describe "an egress proxy (D-135, #918)" do
    @describetag evidence: "D-135"

    @hosts [%{"host" => "register.example.gov", "port" => 443}]

    defp egress(resource, hosts), do: put_in(resource, ["spec", "egress"], hosts)

    defp proxy(cluster, kind) do
      fetch(
        cluster,
        kind,
        "ehos-egress",
        Workload.proxy_name(%{application: "ledger", environment: "production"})
      )
    end

    test "is made for a deployment that names a host, with the rule to it and its address given",
         %{cluster: cluster} do
      run(:add, egress(generation(1, @old), @hosts))

      for kind <- ["ConfigMap", "Service", "NetworkPolicy", "Deployment"] do
        assert proxy(cluster, kind), "the proxy's #{kind}"
      end

      assert proxy(cluster, "ConfigMap")["data"]["squid.conf"] =~
               "acl host_1 dstdomain -n register.example.gov\nacl port_1 port 443\n"

      assert fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-egress-ledger")

      env =
        fetch(cluster, "Deployment", "ehos-env-production", "ledger")
        |> get_in(["spec", "template", "spec", "containers"])
        |> hd()
        |> Map.fetch!("env")
        |> Map.new(&{&1["name"], &1["value"]})

      address = Workload.proxy_address(%{application: "ledger", environment: "production"})
      assert env["EHOS_EGRESS_PROXY"] == address
      assert env["HTTPS_PROXY"] == "http://" <> address
      assert env["NO_PROXY"] =~ ".svc"
    end

    test "is never made for a deployment that names no host", %{cluster: cluster} do
      run(:add, generation(1, @old))

      refute proxy(cluster, "Deployment")
      refute fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-egress-ledger")

      env =
        fetch(cluster, "Deployment", "ehos-env-production", "ledger")
        |> get_in(["spec", "template", "spec", "containers"])
        |> hd()
        |> Map.fetch!("env")

      refute Enum.any?(env, &(&1["name"] == "HTTPS_PROXY"))
    end

    test "goes, with the rule to it, once the deployment names no host", %{cluster: cluster} do
      run(:add, egress(generation(1, @old), @hosts))
      assert proxy(cluster, "Deployment")

      run(:modify, generation(2, @new))

      for kind <- ["ConfigMap", "Service", "NetworkPolicy", "Deployment"] do
        refute proxy(cluster, kind), "the proxy's #{kind} is left"
      end

      refute fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-egress-ledger")
    end

    # D-135 as amended for #902: while the last available spec is put back, only the hosts both
    # specs name.
    test "admits, while a stalled rollout is put back, only the hosts both specs name", %{
      cluster: cluster
    } do
      dropped = %{"host" => "old.example.gov", "port" => 443}
      kept = egress(generation(1, @old), @hosts ++ [dropped])["spec"]

      run(:add, egress(generation(2, @new, %{"lastAvailable" => kept}), @hosts))
      rolled_out(cluster, "2", :stalled)
      run(:reconcile, egress(generation(2, @new, %{"lastAvailable" => kept}), @hosts))

      assert applied_image(cluster) == @old
      config = proxy(cluster, "ConfigMap")["data"]["squid.conf"]
      assert config =~ "register.example.gov"
      refute config =~ "old.example.gov"
    end

    # A worker has no public entry, so no ingress rule: pruning that leaves the rule to its proxy.
    test "keeps the rule to it for a workload with no public entry, writing it nowhere again", %{
      cluster: cluster
    } do
      private = [%{"name" => "web", "port" => 4000, "public" => false}]
      worker = egress(generation(1, @old, %{}, private), @hosts)

      run(:add, worker)
      assert fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-egress-ledger")

      flush_writes()
      run(:reconcile, worker)

      refute_received {:wrote, :delete,
                       {"NetworkPolicy", "ehos-env-production", "ehos-egress-ledger"}}

      assert fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-egress-ledger")
    end

    test "has no host the stalled spec added when the kept spec cannot be put back", %{
      cluster: cluster
    } do
      # A kept spec the operator makes nothing from: its image is not by digest.
      unusable = Map.put(egress(generation(1, @old), @hosts)["spec"], "image", "ledger:latest")

      run(:add, egress(generation(2, @new, %{"lastAvailable" => unusable}), @hosts))
      rolled_out(cluster, "2", :stalled)
      run(:reconcile, egress(generation(2, @new, %{"lastAvailable" => unusable}), @hosts))

      refute proxy(cluster, "Deployment")
    end

    test "goes with a deleted deployment", %{cluster: cluster} do
      run(:add, egress(generation(1, @old), @hosts))
      assert proxy(cluster, "Deployment")

      run(:modify, egress(deployment(deleting: true, data: false), @hosts))

      for kind <- ["ConfigMap", "Service", "NetworkPolicy", "Deployment"] do
        refute proxy(cluster, kind), "the proxy's #{kind} is left"
      end

      refute fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-egress-ledger")
    end
  end

  # An in-memory cluster: `test` receives each write, the finalizers set, and each status applied.
  defp mock_cluster(cluster, test) do
    mock_get(cluster)

    stub(KubeMock, :create, fn _conn, manifest ->
      send(test, {:wrote, :create, key(manifest)})
      Agent.get_and_update(cluster, &created(&1, manifest))
    end)

    stub(KubeMock, :apply, fn _conn, manifest ->
      send(test, {:wrote, :apply, key(manifest)})

      Agent.update(
        cluster,
        &Map.update(&1, key(manifest), stored(manifest), fn old -> deep_merge(old, manifest) end)
      )
    end)

    stub(KubeMock, :merge, fn _conn, object, changes ->
      send(test, {:wrote, :merge, key(object)})
      merged(cluster, object, changes)
    end)

    # As Kube.list/5 answers: an empty selector is refused, never every object.
    stub(KubeMock, :list, fn
      _conn, _api, _kind, _namespace, labels when labels == %{} ->
        {:error, {:invalid, "a list names at least one label"}}

      _conn, _api, kind, namespace, labels ->
        {:ok, listed(cluster, kind, namespace, labels)}
    end)

    stub(KubeMock, :delete, fn _conn, _api, kind, namespace, name ->
      send(test, {:wrote, :delete, {kind, namespace, name}})
      remove(cluster, kind, namespace, name)
    end)

    stub(KubeMock, :put_finalizers, fn _conn, _object, finalizers ->
      send(test, {:finalizers, finalizers})
      :ok
    end)

    stub(KubeMock, :apply_status, fn _conn, object ->
      send(test, {:status_applied, object["metadata"]["name"], object["status"]})
      :ok
    end)
  end

  # The kinds deleted under `name` in the environment's namespace, in the order they went.
  defp entry_deletes(name) do
    receive do
      {:wrote, :delete, {kind, "ehos-env-production", ^name}} ->
        [kind | entry_deletes(name)]
    after
      0 -> []
    end
  end

  defp mock_get(cluster) do
    stub(KubeMock, :get, fn _conn, _api, kind, namespace, name ->
      case Agent.get(cluster, &Map.get(&1, {kind, namespace, name})) do
        nil -> {:error, :not_found}
        object -> {:ok, object}
      end
    end)
  end

  # Reading an object of `kind` answers `answer`; any other is read from the cluster.
  defp mock_get_of(cluster, kind, answer) do
    stub(KubeMock, :get, fn _conn, _api, k, namespace, name ->
      if k == kind, do: answer, else: found(fetch(cluster, k, namespace, name))
    end)
  end

  defp found(nil), do: {:error, :not_found}
  defp found(object), do: {:ok, object}

  # D-150: the schema's read and this pass's write of the Database see it unmarked; from the third
  # read on, the other pass's mark, `annotations`, has landed.
  defp mock_database_marked_after_two_reads(cluster, annotations) do
    reads = :counters.new(1, [])

    stub(KubeMock, :get, fn _conn, _api, kind, namespace, name ->
      object = fetch(cluster, kind, namespace, name)

      if kind == "Database" do
        :counters.add(reads, 1, 1)
        found(marked_after_two_reads(object, :counters.get(reads, 1), annotations))
      else
        found(object)
      end
    end)
  end

  defp marked_after_two_reads(object, reads, annotations) when reads > 2,
    do: put_in(object, ["metadata", "annotations"], annotations)

  defp marked_after_two_reads(object, _reads, _annotations), do: object

  # Writes succeed in the cluster, none of them reported.
  defp mock_writes(cluster) do
    stub(KubeMock, :create, fn _conn, manifest ->
      Agent.get_and_update(cluster, &created(&1, manifest))
    end)

    stub(KubeMock, :delete, fn _conn, _api, kind, namespace, name ->
      remove(cluster, kind, namespace, name)
    end)

    stub(KubeMock, :merge, fn _conn, object, changes -> merged(cluster, object, changes) end)
  end

  # The app role's Secret in ehos-data refuses the given call; the copy's merge is the confirmation.
  defp mock_app_secret_failing(cluster, :delete) do
    mock_writes(cluster)

    stub(KubeMock, :delete, fn
      _conn, _api, "Secret", "ehos-data", @app_secret -> {:error, :timeout}
      _conn, _api, kind, namespace, name -> remove(cluster, kind, namespace, name)
    end)
  end

  defp mock_app_secret_failing(cluster, :create) do
    mock_writes(cluster)

    stub(KubeMock, :create, fn
      _conn, %{"metadata" => %{"namespace" => "ehos-data", "name" => @app_secret}} ->
        {:error, :timeout}

      _conn, manifest ->
        Agent.get_and_update(cluster, &created(&1, manifest))
    end)
  end

  defp mock_app_secret_failing(cluster, :merge) do
    mock_writes(cluster)

    stub(KubeMock, :merge, fn
      _conn, %{"kind" => "Secret"}, _changes -> {:error, :timeout}
      _conn, object, changes -> merged(cluster, object, changes)
    end)
  end

  # Another pass replaces the password's copy right after this one creates it, with `theirs`.
  defp mock_copy_replaced_on_create(cluster, theirs) do
    stub(KubeMock, :create, fn _conn, manifest ->
      result = Agent.get_and_update(cluster, &created(&1, manifest))

      if key(manifest) == {"Secret", "ehos-env-production", @app_secret},
        do:
          update(
            cluster,
            "Secret",
            "ehos-env-production",
            @app_secret,
            &put_in(&1, ["data", "password"], theirs)
          )

      result
    end)
  end

  # Every Secret is made by another pass first; `test` receives the namespace of each create.
  defp mock_copy_made_by_another(test) do
    stub(KubeMock, :create, fn _conn, %{"kind" => "Secret"} = manifest ->
      send(test, {:created, manifest["metadata"]["namespace"]})
      {:error, :already_exists}
    end)
  end

  # Making an object of `kind` answers `answer`; any other is made in the cluster.
  defp mock_create_of(cluster, kind, answer) do
    stub(KubeMock, :create, fn _conn, manifest ->
      if manifest["kind"] == kind,
        do: answer,
        else: Agent.get_and_update(cluster, &created(&1, manifest))
    end)
  end

  # The grants Job is refused, and every other object is there already.
  defp mock_job_not_created do
    stub(KubeMock, :create, fn _conn, manifest ->
      if manifest["kind"] == "Job",
        do: {:error, {:forbidden, "no"}},
        else: {:error, :already_exists}
    end)
  end

  defp mock_every_create(answer),
    do: stub(KubeMock, :create, fn _conn, _manifest -> answer end)

  # Applying an object of `kind` answers `answer`; any other succeeds, and is not kept.
  defp mock_apply_of(kind, answer) do
    stub(KubeMock, :apply, fn _conn, manifest ->
      if manifest["kind"] == kind, do: answer, else: :ok
    end)
  end

  defp mock_every_apply(answer),
    do: stub(KubeMock, :apply, fn _conn, _manifest -> answer end)

  defp mock_every_merge(answer),
    do: stub(KubeMock, :merge, fn _conn, _object, _changes -> answer end)

  # Every merge succeeds, and `test` receives its kind and changes.
  defp mock_merge_reported(test) do
    stub(KubeMock, :merge, fn _conn, object, changes ->
      send(test, {:merged, object["kind"], changes})
      :ok
    end)
  end

  defp mock_every_delete(answer),
    do: stub(KubeMock, :delete, fn _conn, _api, _kind, _ns, _name -> answer end)

  # Every deletion succeeds, and `test` receives its kind and name.
  defp mock_delete_reported(test) do
    stub(KubeMock, :delete, fn _conn, _api, kind, _namespace, name ->
      send(test, {:deleted, kind, name})
      :ok
    end)
  end

  defp mock_every_list(answer),
    do: stub(KubeMock, :list, fn _conn, _api, _kind, _ns, _labels -> answer end)

  # Pods cannot be listed, and nothing else is listed.
  defp mock_only_pods_unlisted do
    stub(KubeMock, :list, fn _conn, "v1", "Pod", _namespace, _labels -> {:error, :timeout} end)
  end

  # Pods cannot be listed; anything else is listed from the cluster.
  defp mock_pods_unlisted(cluster) do
    stub(KubeMock, :list, fn
      _conn, "v1", "Pod", _namespace, _labels -> {:error, :timeout}
      _conn, _api, kind, namespace, labels -> {:ok, listed(cluster, kind, namespace, labels)}
    end)
  end

  # A list of pods fails the test.
  defp mock_pods_not_listed do
    stub(KubeMock, :list, fn _conn, "v1", "Pod", _namespace, _labels -> flunk("listed") end)
  end

  defp mock_every_put_finalizers(answer),
    do: stub(KubeMock, :put_finalizers, fn _conn, _object, _finalizers -> answer end)
end
