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

  alias Ehos.NatsJwt
  alias Ehos.Operator.Nats.{ConnectorMock, Keys, Nkey, Streams, Users}

  alias Ehos.Operator.{
    Binding,
    BusProxy,
    DeploymentController,
    Environment,
    KubeMock,
    ProvisionJob,
    Rollout,
    SettingsMock,
    Workload
  }

  @moduletag evidence: "D-54"
  @moduletag :capture_log

  @binding %Binding{
    application: "ledger",
    environment: "production",
    resource: "shared",
    schema: "ehos_ledger_production"
  }

  @app_secret "ehos-role-ehos-ledger-production-app"
  # D-198, D-202: on a database outside the installation, the password in ehos-data is named after
  # the resource, the application and the environment.
  @data_app_secret "ehos-role-shared.ledger.production-app"
  # The uid of the environment's namespace, which names its addresses (D-117, #828).
  @namespace_uid "6c1f0e3a-0000-4000-8000-000000000000"
  # D-172: the uid of the EhosEnvironment its namespace was made for.
  @environment_uid "e7a0c2d4-0000-4000-8000-000000000000"
  # A password as the operator makes them, 43 URL-safe characters, written before a pass stopped.
  @stopped String.duplicate("s", 43)

  # The uid of the chart's instance's Cluster.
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

    %{cluster: cluster}
  end

  defp address(host_label), do: Workload.address_name(@namespace_uid, host_label)

  defp key(%{"kind" => kind, "metadata" => metadata}),
    do: {kind, metadata["namespace"], metadata["name"]}

  # The API server keeps stringData as base64 data, and versions every object.
  defp stored(%{"stringData" => _string_data} = manifest), do: stored(string_data(manifest))

  defp stored(manifest) do
    manifest
    |> put_in([Access.key("metadata", %{}), "resourceVersion"], "1")
    |> put_in(["metadata", "generation"], 1)
  end

  defp string_data(%{"stringData" => string_data} = manifest) do
    data = Map.new(string_data, fn {key, value} -> {key, Base.encode64(value)} end)
    manifest |> Map.delete("stringData") |> Map.put("data", data)
  end

  defp string_data(manifest), do: manifest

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

  # D-196: a deployment on the chart's database outside the installation, with the place the
  # register resolved, which is the entry's (mock_settings_listing/2).
  defp outside(opts \\ []),
    do: put_in(deployment(opts), ["spec", "data", "location"], placed([]))

  # The place of the chart's database outside the installation, with `changes`.
  defp placed(changes) do
    Map.merge(
      %{
        "provider" => "external",
        "host" => "billing-db.example.com",
        "port" => 5432,
        "database" => "apps"
      },
      Map.new(changes, fn {key, value} -> {Atom.to_string(key), value} end)
    )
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

  # The binding's two roles and two groups (D-171), each a DatabaseRole in ehos-data.
  @role_objects for role <- ~w(owner app read write), do: "ehos-ledger-production-#{role}"

  # What CloudNativePG does once the operator has written the roles, the groups and the schema.
  defp applied_by_cloudnativepg(cluster, generation \\ 1) do
    for role <- @role_objects,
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
    name = Binding.job_name(@binding, settings(), @instance_uid)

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

      # D-171: the two groups, with no password of their own.
      for group <- [:read, :write] do
        written = fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-#{group}")
        assert written["spec"] == Binding.group_role(@binding, group)["spec"]

        refute fetch(cluster, "Secret", "ehos-data", "ehos-role-ehos-ledger-production-#{group}")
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

      # No grants before the roles, the groups and the schema exist.
      refute fetch(
               cluster,
               "Job",
               "ehos-env-production",
               Binding.job_name(@binding, settings(), @instance_uid)
             )
    end

    test "runs the grants Job once CloudNativePG has applied them, and is ready when it succeeds",
         %{
           cluster: cluster
         } do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)

      assert %{"status" => "False", "reason" => "Granting"} =
               data_ready(run(:reconcile, deployment()))

      assert fetch(
               cluster,
               "Job",
               "ehos-env-production",
               Binding.job_name(@binding, settings(), @instance_uid)
             )

      job_succeeded(cluster)

      assert %{"status" => "True", "reason" => "Provisioned"} =
               data_ready(run(:reconcile, deployment()))
    end

    # D-171: the grants give the groups their privileges, so they wait for both.
    test "runs no grants Job while CloudNativePG has not applied a group", %{cluster: cluster} do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)

      update(
        cluster,
        "DatabaseRole",
        "ehos-data",
        "ehos-ledger-production-write",
        &Map.delete(&1, "status")
      )

      assert %{"reason" => "Provisioning", "message" => message} =
               data_ready(run(:reconcile, deployment()))

      assert message == "CloudNativePG has not applied the roles, the groups and the schema yet."

      refute fetch(
               cluster,
               "Job",
               "ehos-env-production",
               Binding.job_name(@binding, settings(), @instance_uid)
             )
    end

    # D-171: a binding granted before its groups existed, by the Job of an earlier version, gets
    # them, and its Job runs again under the new name, which gives them their privileges.
    test "a binding granted by an earlier version gets its groups, and is granted again", %{
      cluster: cluster
    } do
      earlier =
        put_in(deployment(), ["status"], %{"grantsJob" => "ehos-grants-ledger-0123456789"})

      for role <- [:owner, :app],
          do: put(cluster, Binding.database_role(@binding, role, settings()))

      run(:modify, earlier)

      for group <- ["read", "write"],
          do:
            assert(fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-#{group}"))

      applied_by_cloudnativepg(cluster)
      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, earlier))

      assert fetch(
               cluster,
               "Job",
               "ehos-env-production",
               Binding.job_name(@binding, settings(), @instance_uid)
             )
    end

    # #1536: an instance made again under its name has no roles' grants; its Cluster's uid is
    # another, so the Job's name is too, and the binding is granted again.
    test "an instance made again under its name is granted again", %{cluster: cluster} do
      granted(cluster)

      granted =
        put_in(deployment(), ["status"], %{
          "grantsJob" => Binding.job_name(@binding, settings(), @instance_uid)
        })

      assert %{"reason" => "Provisioned"} = data_ready(run(:reconcile, granted))

      update(
        cluster,
        "Cluster",
        "ehos-data",
        "shared",
        &put_in(&1, ["metadata", "uid"], "a-later-uid")
      )

      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, granted))

      assert fetch(
               cluster,
               "Job",
               "ehos-env-production",
               Binding.job_name(@binding, settings(), "a-later-uid")
             )
    end

    # D-171: a binding no longer makes the managing role or its password, and its grants wait for
    # nothing of it; `Ehos.Operator.SessionsRole` disarms and drops it on every instance.
    test "writes nothing of the instance's managing role", %{cluster: cluster} do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)
      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, deployment()))
      job_succeeded(cluster)
      assert %{"reason" => "Provisioned"} = data_ready(run(:reconcile, deployment()))

      refute fetch(cluster, "DatabaseRole", "ehos-data", "shared-ehos-sessions")
      refute fetch(cluster, "Secret", "ehos-data", "ehos-sessions-shared")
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
    # is granted again, the EXECUTE revoke and the revocation of ehos_sessions's privileges with it.
    test "runs the grants Job again for a binding an earlier image granted", %{cluster: cluster} do
      earlier =
        put_in(deployment(), ["status"], %{"grantsJob" => "ehos-grants-ledger-0123456789"})

      run(:add, earlier)
      applied_by_cloudnativepg(cluster)

      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, earlier))

      assert fetch(
               cluster,
               "Job",
               "ehos-env-production",
               Binding.job_name(@binding, settings(), @instance_uid)
             )
    end

    # #892: on a node with no CPU to spare, the Job's pod waits until the Job's deadline.
    test "says why when the scheduler cannot place the grants Job's pod", %{cluster: cluster} do
      run(:add, deployment())
      applied_by_cloudnativepg(cluster)
      run(:reconcile, deployment())
      grants = Binding.job_name(@binding, settings(), @instance_uid)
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
      grants = Binding.job_name(@binding, settings(), @instance_uid)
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
      grants = Binding.job_name(@binding, settings(), @instance_uid)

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
        Binding.job_name(@binding, settings(), @instance_uid),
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

  # D-170: the chart says which resources are outside the installation, and the operator takes
  # the provider from there alone. Until it provisions there, a deployment bound to one fails, and
  # nothing of the instance's is read or written.
  describe "a database outside the installation" do
    setup %{cluster: cluster} do
      mock_settings_listing("shared")
      mock_get_recording(cluster, self())
      :ok
    end

    test "waits for the database's check, and writes nothing before it", %{cluster: cluster} do
      result = run(:add, outside())

      assert %{"status" => "False", "reason" => "ResourceNotChecked"} = data_ready(result)
      refute_received {:wrote, _verb, {_kind, "ehos-data", _name}}
      refute_received {:read, _kind, "ehos-data", _name}
      refute fetch(cluster, "Secret", "ehos-env-production", @app_secret)
    end

    # D-196: an upgrade the check before it did not hold gave the operator another place for the
    # entry than the register resolved for the binding: nothing is written for it, and nothing
    # read in ehos-data.
    test "waits with ResourceMoved where the entry is not the place the binding was made at",
         %{cluster: cluster} do
      checked(cluster)

      for {why, place} <- [
            {"another host", placed(host: "elsewhere.example.com")},
            {"another port", placed(port: 6432)},
            {"another database", placed(database: "other")},
            {"an instance", %{"provider" => "cloudnativepg"}}
          ] do
        deployment = put_in(outside(), ["spec", "data", "location"], place)

        assert %{"status" => "False", "reason" => "ResourceMoved", "message" => message} =
                 data_ready(run(:add, deployment)),
               why

        assert message =~ "puts the entry shared back as it was.", why
      end

      refute_received {:wrote, _verb, {_kind, "ehos-data", _name}}
      refute_received {:read, _kind, "ehos-data", _name}
      refute fetch(cluster, "Secret", "ehos-env-production", @app_secret)
      refute fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-data-ledger")
    end

    test "takes a host with one trailing dot for the same place", %{cluster: cluster} do
      checked(cluster)

      deployment =
        put_in(outside(), ["spec", "data", "location"], placed(host: "billing-db.example.com."))

      run(:add, deployment)

      assert provisioning_job(cluster)
    end

    # D-196: a deployment decided before the place was recorded says nothing; on a database
    # outside the installation it waits until it is deployed again.
    test "waits with ResourceMoved for a deployment that does not say its place",
         %{cluster: cluster} do
      checked(cluster)

      assert %{"reason" => "ResourceMoved", "message" => message} =
               data_ready(run(:add, deployment()))

      assert message =~ "Deploy the application again."
      refute fetch(cluster, "Secret", "ehos-env-production", @app_secret)
    end

    # D-196: the entry left the chart's list, or moved to the instances': the operator would take
    # the instance's path.
    test "waits with ResourceMoved for a place outside that the settings give as an instance",
         %{cluster: cluster} do
      stub(SettingsMock, :environment, fn -> settings() end)

      assert %{"reason" => "ResourceMoved", "message" => message} =
               data_ready(run(:add, outside()))

      assert message =~ "now give the instance shared."
      refute fetch(cluster, "Secret", "ehos-env-production", @app_secret)
      refute fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-owner")
    end

    test "stops at a check that does not pass, with what it found", %{cluster: cluster} do
      checked(cluster, "False", "certificate: The server's certificate does not verify.")

      assert %{"reason" => "ResourceNotFit", "message" => message} =
               data_ready(run(:add, outside()))

      assert message ==
               "The check of the database shared does not pass: certificate: The server's " <>
                 "certificate does not verify. The administrator of the installation fixes " <>
                 "what the check says."

      refute_received {:wrote, _verb, {_kind, "ehos-data", _name}}
    end

    test "waits on a failed check of the entry before, as the governance plane reads it",
         %{cluster: cluster} do
      checked(cluster, "False", "certificate: The server's certificate does not verify.", 99)

      assert %{"reason" => "ResourceNotChecked"} = data_ready(run(:add, outside()))
    end

    # A Job of the entry before that ends after the entry changed: its result carries the object's
    # generation on the condition, and its own in the status.
    test "waits on a result of a Job that checked the entry before, passed or failed",
         %{cluster: cluster} do
      for {status, message} <- [{"True", "Every line of the check passed."}, {"False", "No."}] do
        checked(cluster, status, message, 1, 0)

        assert %{"reason" => "ResourceNotChecked"} = data_ready(run(:add, outside())),
               status
      end
    end

    # The operator rolls with the chart's new values before Helm's hook writes the object again:
    # a Fit for the entry before is no check of the entry now.
    test "waits for a check of the entry as the operator's settings list it", %{cluster: cluster} do
      checked(cluster)

      update(
        cluster,
        "EhosResource",
        "ehos-system",
        "shared",
        &put_in(&1, ["spec", "managingRoleSecret"], "an-earlier-role")
      )

      assert %{"reason" => "ResourceNotChecked"} = data_ready(run(:add, outside()))
      refute_received {:wrote, _verb, {_kind, "ehos-data", _name}}
    end

    # #1720: a pass that does not say what it signed in with, which an operator before it wrote,
    # is no pass the provisioning Job can hold itself to.
    test "waits for a pass that says what the check signed in with", %{cluster: cluster} do
      checked(cluster)

      update(cluster, "EhosResource", "ehos-system", "shared", fn resource ->
        Map.update!(resource, "status", &Map.delete(&1, "checkedWith"))
      end)

      assert %{"reason" => "ResourceNotChecked", "message" => message} =
               data_ready(run(:add, outside()))

      assert message =~ "does not say what it signed in with"
      refute_received {:wrote, _verb, {_kind, "ehos-data", _name}}
    end

    test "tells the provisioning Job what the check's pass signed in with", %{cluster: cluster} do
      checked(cluster)
      run(:add, outside())
      env = hd(provisioning_job(cluster)["spec"]["template"]["spec"]["containers"])["env"]

      assert %{"name" => "EHOS_CHECKED_CA_DIGEST", "value" => checked_with()["caDigest"]} in env
      assert %{"name" => "EHOS_CHECKED_ROLE", "value" => checked_with()["role"]} in env
    end

    test "waits for a check of the object's current generation", %{cluster: cluster} do
      checked(cluster, "True", "Every line of the check passed.", 1)

      update(
        cluster,
        "EhosResource",
        "ehos-system",
        "shared",
        &put_in(&1, ["metadata", "generation"], 2)
      )

      assert %{"reason" => "ResourceNotChecked"} = data_ready(run(:add, outside()))
    end

    test "writes the passwords, the rule to the ranges and the provisioning Job, and reads no " <>
           "instance's Cluster or Database",
         %{cluster: cluster} do
      checked(cluster)

      assert %{"reason" => "Provisioning"} = data_ready(run(:add, outside()))

      assert fetch(cluster, "Secret", "ehos-data", @data_app_secret)
      copy = fetch(cluster, "Secret", "ehos-env-production", @app_secret)

      assert Base.decode64!(copy["data"]["uri"]) =~
               ~r|\Apostgresql://ehos_ledger_production_app:[A-Za-z0-9_-]{43}@billing-db.example.com:5432/apps\z|

      rule = fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-data-ledger")

      assert rule["spec"]["egress"] == [
               %{
                 "to" => [%{"ipBlock" => %{"cidr" => "10.20.0.0/24"}}],
                 "ports" => [%{"port" => 5432, "protocol" => "TCP"}]
               }
             ]

      job = provisioning_job(cluster)
      assert job["metadata"]["labels"] == %{"ehos.empowered.house/resource-provision" => "shared"}
      container = hd(job["spec"]["template"]["spec"]["containers"])
      assert container["command"] == ["/app/bin/ehos", "eval", "Ehos.Operator.Provision.run()"]

      for kind <- ["Cluster", "Database"],
          do: refute_received({:read, ^kind, "ehos-data", _name})
    end

    # #1821: `a` in `b-c` and `a-b` in `c` name one schema. The governance plane frees the name
    # when the first one's environment is removed, and its roles and their passwords in ehos-data
    # are kept; outside the installation no DatabaseRole says whose they are. The second one's
    # deployment writes its own passwords, and leaves the kept binding's as they were. The kept
    # binding here has other names and this binding's schema, as `a` in `b-c` has `a-b` in `c`'s:
    # ledger in production has no such pair.
    test "leaves the passwords in ehos-data of a kept binding of the same schema's name",
         %{cluster: cluster} do
      checked(cluster)
      kept = %{@binding | application: "ledger-production", environment: "kept"}
      for role <- [:owner, :app], do: put(cluster, kept_password(kept, role))

      assert %{"reason" => "Provisioning"} = data_ready(run(:add, outside()))

      for role <- [:owner, :app] do
        name = Binding.data_secret_name(kept, role, external_settings())

        assert %{
                 "metadata" => %{"labels" => %{"ehos.empowered.house/environment" => "kept"}},
                 "data" => %{"password" => password}
               } = fetch(cluster, "Secret", "ehos-data", name)

        assert Base.decode64!(password) == @stopped

        ours = Binding.data_secret_name(@binding, role, external_settings())

        assert %{
                 "metadata" => %{
                   "labels" => %{"ehos.empowered.house/environment" => "production"}
                 }
               } =
                 fetch(cluster, "Secret", "ehos-data", ours)
      end
    end

    # #1846: ledger in production was bound to another database outside the installation, and its
    # environment removed with its data, roles and passwords in ehos-data kept. The environment
    # made again binds ledger to this one: the same names, and no role here for the claim to
    # refuse. Its deployment writes its own passwords, and leaves the kept binding's as they were.
    test "leaves the passwords in ehos-data of a kept binding of the same names on another database outside",
         %{cluster: cluster} do
      checked(cluster)
      kept = %{@binding | resource: "elsewhere"}

      kept_settings =
        update_in(external_settings().external_resources, &Map.put(&1, "elsewhere", &1["shared"]))

      for role <- [:owner, :app], do: put(cluster, kept_password(kept, role, kept_settings))

      assert %{"reason" => "Provisioning"} = data_ready(run(:add, outside()))

      for role <- [:owner, :app] do
        name = Binding.data_secret_name(kept, role, kept_settings)

        assert %{"data" => %{"password" => password}} =
                 fetch(cluster, "Secret", "ehos-data", name)

        assert Base.decode64!(password) == @stopped
        assert fetch(cluster, "Secret", "ehos-data", data_secret(role))
      end
    end

    test "runs the grants Job against the database outside once the provisioning succeeded",
         %{cluster: cluster} do
      checked(cluster)
      run(:add, outside())
      provisioning = provisioning_job(cluster)

      provisioning_finished(
        cluster,
        provisioning,
        ~s({"provisioned":true,"reason":"Provisioned","message":"Done."})
      )

      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, outside()))

      grants = Binding.job_name(@binding, external_settings(), provisioning["metadata"]["name"])
      job = fetch(cluster, "Job", "ehos-env-production", grants)
      pod = job["spec"]["template"]["spec"]
      env = Map.new(hd(pod["containers"])["env"], &{&1["name"], &1["value"]})

      assert %{"PGHOST" => "billing-db.example.com", "PGPORT" => "5432", "PGDATABASE" => "apps"} =
               env

      assert %{"name" => "data-ca", "configMap" => %{"name" => "ehos-data-ca-shared"}} in pod[
               "volumes"
             ]

      update(
        cluster,
        "Job",
        "ehos-env-production",
        grants,
        &Map.put(&1, "status", %{"succeeded" => 1})
      )

      result = run(:reconcile, outside())

      assert %{"status" => "True", "reason" => "Provisioned"} = data_ready(result)
      assert status(result)["grantsJob"] == grants
    end

    # #1737: data dropped by hand, or a binding started again without data, is seen only by a
    # provisioning that runs; a later deployment of the same binding runs its own.
    test "runs a provisioning Job again for each deployment, though its binding is the same", %{
      cluster: cluster
    } do
      checked(cluster)
      first = put_in(outside(), ["spec", "deployment"], "decision-1")
      run(:add, first)
      provisioning = provisioning_job(cluster)

      provisioning_finished(
        cluster,
        provisioning,
        ~s({"provisioned":true,"reason":"Provisioned","message":"Done."})
      )

      grants = Binding.job_name(@binding, external_settings(), provisioning["metadata"]["name"])
      flush_writes()

      next =
        outside()
        |> put_in(["spec", "deployment"], "decision-2")
        |> put_in(["status"], %{"grantsJob" => grants})

      run(:reconcile, next)

      assert_received {:wrote, :create,
                       {"Job", "ehos-data", "ehos-provision-ledger-" <> _ = name}}

      refute name == provisioning["metadata"]["name"]
    end

    test "waits, with the Job's reason, when the provisioning is refused", %{cluster: cluster} do
      checked(cluster)
      run(:add, outside())

      provisioning_finished(
        cluster,
        provisioning_job(cluster),
        ~s({"provisioned":false,"reason":"SchemaTaken","message":"The schema ehos_ledger_production is owned by another role."})
      )

      assert %{"reason" => "SchemaTaken", "message" => message} =
               data_ready(run(:reconcile, outside()))

      assert message ==
               "The schema ehos_ledger_production is owned by another role. EHOS tries again " <>
                 "within 5 minutes."

      refute Enum.any?(
               Agent.get(cluster, &Map.keys(&1)),
               &match?({"Job", "ehos-env-production", _name}, &1)
             )
    end

    # `ledger` in `production` and `ledger-production`'s twin name one schema, and so one
    # password's Secret in ehos-data: a removal kept the other's roles on an instance, with their
    # DatabaseRoles, which CloudNativePG reloads that Secret into.
    test "refuses a binding whose roles' objects, kept on an instance, are another's", %{
      cluster: cluster
    } do
      checked(cluster)
      other = %{@binding | application: "ledger-production-x"}

      put(cluster, %{
        Binding.database_role(@binding, :owner, settings())
        | "metadata" => %{
            "name" => Binding.role_object_name(@binding, :owner),
            "namespace" => "ehos-data",
            "labels" => Binding.labels(%{other | application: "ledger-x"})
          }
      })

      flush_writes()

      assert %{"reason" => "RoleTaken", "message" => message} =
               data_ready(run(:add, outside()))

      assert message ==
               "The roles of ehos_ledger_production are another binding's, kept on an instance."

      refute_received {:wrote, _verb, {"Secret", "ehos-data", _name}}
    end

    # #1820: the chart gives the operator its Role in ehos-data whatever it lists, so a refused
    # read of the role objects is no proof that none is there.
    test "writes no password where it may not read role objects, and waits", %{cluster: cluster} do
      checked(cluster)

      stub(KubeMock, :get, fn
        _conn, _api, "DatabaseRole", _namespace, _name -> {:error, {:forbidden, "no Role"}}
        _conn, _api, kind, namespace, name -> found(fetch(cluster, kind, namespace, name))
      end)

      assert %{"reason" => "RoleNotApplied"} = data_ready(run(:add, outside()))
      refute_received {:wrote, _verb, {"Secret", "ehos-data", _name}}
    end

    test "waits for the grants Job once it is there, and runs no provisioning again", %{
      cluster: cluster
    } do
      checked(cluster)
      run(:add, outside())
      provisioning = provisioning_job(cluster)

      provisioning_finished(
        cluster,
        provisioning,
        ~s({"provisioned":true,"reason":"Provisioned","message":"Done."})
      )

      run(:reconcile, outside())
      # The provisioning Job goes with its TTL while the grants Job still runs.
      remove(cluster, "Job", "ehos-data", provisioning["metadata"]["name"])
      flush_writes()

      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, outside()))
      refute_received {:wrote, :create, {"Job", "ehos-data", _name}}
    end

    test "reads the result of the Job's own pod, not of an earlier Job's of its name", %{
      cluster: cluster
    } do
      checked(cluster)
      run(:add, outside())
      provisioning = provisioning_job(cluster)
      name = provisioning["metadata"]["name"]

      update(cluster, "Job", "ehos-data", name, fn job ->
        job
        |> put_in(["spec", "selector"], %{
          "matchLabels" => %{"batch.kubernetes.io/controller-uid" => "now"}
        })
        |> Map.put("status", %{"conditions" => [%{"type" => "Complete", "status" => "True"}]})
      end)

      for {pod, uid} <- [{"earlier", "before"}, {"now", "now"}] do
        put(cluster, %{
          "apiVersion" => "v1",
          "kind" => "Pod",
          "metadata" => %{
            "name" => pod,
            "namespace" => "ehos-data",
            "labels" => %{
              "batch.kubernetes.io/job-name" => name,
              "batch.kubernetes.io/controller-uid" => uid
            }
          }
        })
      end

      stub(KubeMock, :log, fn
        _conn, "ehos-data", "now", _bytes ->
          {:ok, ~s(ehos-provision {"provisioned":true,"reason":"Provisioned","message":"Done."})}

        _conn, "ehos-data", "earlier", _bytes ->
          {:ok, ~s(ehos-provision {"provisioned":false,"reason":"SchemaTaken","message":"No."})}
      end)

      assert %{"reason" => "Granting"} = data_ready(run(:reconcile, outside()))
    end

    test "says the check cannot be read, a Job that cannot be made, and one that runs", %{
      cluster: cluster
    } do
      mock_get_of(cluster, "EhosResource", {:error, :timeout})
      assert %{"reason" => "ResourceNotChecked"} = data_ready(run(:add, outside()))

      mock_get(cluster)
      checked(cluster)
      mock_create_of(cluster, "Job", {:error, :timeout})
      assert %{"reason" => "ProvisioningNotStarted"} = data_ready(run(:reconcile, outside()))

      mock_cluster(cluster, self())
      run(:reconcile, outside())

      assert %{"reason" => "Provisioning", "message" => message} =
               data_ready(run(:reconcile, outside()))

      assert message =~
               ~r/\AThe provisioning Job ehos-provision-ledger-[0-9a-f]{10} is running\.\z/
    end

    test "waits while the Job's result cannot be read", %{cluster: cluster} do
      checked(cluster)
      run(:add, outside())
      provisioning = provisioning_job(cluster)

      provisioning_finished(
        cluster,
        provisioning,
        ~s({"provisioned":true,"reason":"Provisioned","message":"Done."})
      )

      stub(KubeMock, :log, fn _conn, _namespace, _pod, _bytes -> {:error, :timeout} end)

      assert %{"reason" => "Provisioning", "message" => message} =
               data_ready(run(:reconcile, outside()))

      assert message =~ "result cannot be read now"
    end

    # A password replaced while a provisioning runs: the Job with the earlier one must not set it
    # after the next sets the new one.
    test "starts no provisioning while an earlier one of the application runs", %{
      cluster: cluster
    } do
      checked(cluster)
      run(:add, outside())
      earlier = provisioning_job(cluster)["metadata"]["name"]

      # The copy made again with a new password, as the API server would give it a new uid.
      update(
        cluster,
        "Secret",
        "ehos-env-production",
        @app_secret,
        &put_in(&1, ["metadata", "uid"], "a-later-copy")
      )

      flush_writes()

      assert %{"reason" => "Provisioning", "message" => message} =
               data_ready(run(:reconcile, outside()))

      assert message ==
               "The Job #{earlier}, which provisions or removes the same application's data, " <>
                 "is still running; the provisioning Job waits for it."

      refute_received {:wrote, :create, {"Job", "ehos-data", _name}}
    end

    test "says a Job that ended without a result failed", %{cluster: cluster} do
      checked(cluster)
      run(:add, outside())
      provisioning_finished(cluster, provisioning_job(cluster), "** (RuntimeError) stopped")

      assert %{"reason" => "ProvisioningFailed"} = data_ready(run(:reconcile, outside()))
    end

    # D-170: no data session is opened there, so a rollout ends none and waits for none, and
    # nothing in ehos-data is listed for them.
    test "holds no rollout for data sessions", %{cluster: cluster} do
      checked(cluster)
      run(:add, outside())
      provisioning = provisioning_job(cluster)

      provisioning_finished(
        cluster,
        provisioning,
        ~s({"provisioned":true,"reason":"Provisioned","message":"Done."})
      )

      run(:reconcile, outside())
      grants = Binding.job_name(@binding, external_settings(), provisioning["metadata"]["name"])

      update(
        cluster,
        "Job",
        "ehos-env-production",
        grants,
        &Map.put(&1, "status", %{"succeeded" => 1})
      )

      stub(KubeMock, :list, fn
        _conn, _api, "DatabaseRole", _namespace, _labels -> flunk("listed DatabaseRoles")
        _conn, _api, kind, namespace, labels -> {:ok, listed(cluster, kind, namespace, labels)}
      end)

      result = run(:reconcile, outside())

      assert %{"status" => "True"} = ready(result)
      refute status(result)["sessionsEnded"]
    end

    test "gives the workload the database outside's own CA", %{cluster: cluster} do
      checked(cluster)
      run(:add, outside())
      provisioning = provisioning_job(cluster)

      provisioning_finished(
        cluster,
        provisioning,
        ~s({"provisioned":true,"reason":"Provisioned","message":"Done."})
      )

      run(:reconcile, outside())
      grants = Binding.job_name(@binding, external_settings(), provisioning["metadata"]["name"])

      update(
        cluster,
        "Job",
        "ehos-env-production",
        grants,
        &Map.put(&1, "status", %{"succeeded" => 1})
      )

      run(:reconcile, outside())

      volumes =
        fetch(cluster, "Deployment", "ehos-env-production", "ledger")["spec"]["template"]["spec"][
          "volumes"
        ]

      assert %{"name" => "data-ca", "configMap" => %{"name" => "ehos-data-ca-shared"}} in volumes
    end

    # Nothing was made in ehos-data for this binding, so its removal neither looks nor waits there,
    # also where the operator may not, as under a chart from before #1820 that listed no instance.
    test "is let go when deleted, without looking in ehos-data", %{cluster: cluster} do
      run(:add, outside())
      mock_list_refused_in_data(cluster)

      run(:modify, outside(deleting: true))

      assert_received {:finalizers, []}
      refute_received {:read, _kind, "ehos-data", _name}
    end

    # D-100, D-170: the provisioning Job asked to remove finds the binding's schema there; the
    # reclaim Job drops it as its owner; a second removal Job drops the roles and the groups; then
    # their passwords in ehos-data go.
    test "takes its data down in an ephemeral environment: the schema, then the roles, then the passwords",
         %{cluster: cluster} do
      provisioned_to_remove(cluster)

      assert %{"name" => "EHOS_RECLAIM", "value" => "delete"} in job_env(
               provisioning_job(cluster)
             )

      # The first removal Job, before anything is dropped.
      assert %{"reason" => "Reclaiming", "message" => message} = removed_pass()
      assert message == "The removal Job #{removal_name(:before_reclaim)} is starting."
      refute reclaim_job(cluster)
      first = removal_job(cluster, :before_reclaim)

      assert Enum.take(job_env(first), -3) == [
               %{"name" => "EHOS_APPLICATION", "value" => "ledger"},
               %{"name" => "EHOS_ENVIRONMENT", "value" => "production"},
               %{"name" => "EHOS_ACTION", "value" => "remove"}
             ]

      refute Enum.any?(job_env(first), &(Map.has_key?(&1, "valueFrom") and &1["name"] =~ "EHOS_"))

      provisioning_finished(cluster, first, schema_not_dropped())

      # The reclaim Job, as the owner role, on the database outside.
      assert %{"reason" => "Reclaiming"} = removed_pass()
      [container] = reclaim_job(cluster)["spec"]["template"]["spec"]["containers"]
      assert container["command"] == ["/app/bin/ehos", "eval", "Ehos.Operator.Reclaim.run()"]
      assert %{"name" => "PGHOST", "value" => "billing-db.example.com"} in container["env"]
      refute removal_job(cluster, :after_reclaim)

      reclaim_job_status(cluster, %{"succeeded" => 1})
      assert %{"reason" => "Reclaiming", "message" => message} = removed_pass()
      assert message == "The removal Job #{removal_name(:after_reclaim)} is starting."
      assert fetch(cluster, "Secret", "ehos-data", @data_app_secret)

      provisioning_finished(
        cluster,
        removal_job(cluster, :after_reclaim),
        ~s({"removed":true,"reason":"Removed","message":"Dropped."})
      )

      run(:reconcile, outside(deleting: true) |> reclaiming())
      assert_received {:finalizers, []}

      for role <- [:owner, :app] do
        refute fetch(cluster, "Secret", "ehos-data", data_secret(role))
      end
    end

    # A binding whose provisioning never made its roles or its schema has nothing there for a
    # reclaim Job to sign in to.
    test "runs no reclaim Job where the binding has no schema there", %{cluster: cluster} do
      provisioned_to_remove(cluster)
      removed_pass()

      provisioning_finished(
        cluster,
        removal_job(cluster, :before_reclaim),
        ~s({"removed":true,"reason":"Removed","message":"Dropped."})
      )

      run(:reconcile, outside(deleting: true) |> reclaiming())

      assert_received {:finalizers, []}
      refute reclaim_job(cluster)
      refute fetch(cluster, "Secret", "ehos-data", @data_app_secret)
    end

    # A deployment of the same name made again within a removal Job's time to live is not taken
    # for gone by that Job's result.
    test "reads no result of an earlier deployment's removal Job of the same name", %{
      cluster: cluster
    } do
      provisioned_to_remove(cluster)
      removed_pass("uid-earlier")

      provisioning_finished(
        cluster,
        fetch(cluster, "Job", "ehos-data", removal_name(:before_reclaim, "uid-earlier")),
        ~s({"removed":true,"reason":"Removed","message":"Dropped."})
      )

      assert removed_pass("uid-later") |> Map.take(["reason", "message"]) == %{
               "reason" => "Reclaiming",
               "message" =>
                 "The removal Job #{removal_name(:before_reclaim, "uid-later")} is starting."
             }

      refute_received {:finalizers, []}
    end

    test "starts no removal while a provisioning of the application runs", %{cluster: cluster} do
      environment_object(cluster, "ephemeral")
      checked(cluster)
      run(:add, outside() |> reclaiming())
      provisioning = provisioning_job(cluster)["metadata"]["name"]

      assert removed_pass() |> Map.take(["reason", "message"]) == %{
               "reason" => "Reclaiming",
               "message" =>
                 "The Job #{provisioning}, which provisions or removes the same application's " <>
                   "data, is still running; the removal Job waits for it."
             }

      refute removal_job(cluster, :before_reclaim)
      refute reclaim_job(cluster)
    end

    # D-170: a role it did not mark keeps all four, the schema, and their passwords.
    test "waits, with the Job's reason, and drops nothing, when the removal is refused", %{
      cluster: cluster
    } do
      provisioned_to_remove(cluster)
      removed_pass()

      provisioning_finished(
        cluster,
        removal_job(cluster, :before_reclaim),
        ~s({"removed":false,"reason":"RoleKept","message":"The role ehos_ledger_production_app is kept."})
      )

      assert removed_pass() |> Map.take(["reason", "message"]) == %{
               "reason" => "RoleKept",
               "message" =>
                 "The role ehos_ledger_production_app is kept. EHOS tries again within 5 minutes."
             }

      refute reclaim_job(cluster)
      assert fetch(cluster, "Secret", "ehos-data", @data_app_secret)
      refute_received {:finalizers, []}
    end

    test "says a removal Job that ended without a result failed", %{cluster: cluster} do
      provisioned_to_remove(cluster)
      removed_pass()

      provisioning_finished(
        cluster,
        removal_job(cluster, :before_reclaim),
        "** (RuntimeError) stopped"
      )

      assert %{"reason" => "RemovalFailed"} = removed_pass()
      refute_received {:finalizers, []}
    end

    # D-170: a database that does not answer holds the teardown with the check's reason.
    test "waits with the database's reason when the reclaim Job cannot reach it", %{
      cluster: cluster
    } do
      provisioned_to_remove(cluster)
      removed_pass()
      provisioning_finished(cluster, removal_job(cluster, :before_reclaim), schema_not_dropped())
      removed_pass()

      update(cluster, "EhosResource", "ehos-system", "shared", fn resource ->
        put_in(resource, ["status", "checks"], [
          %{
            "name" => "reachable",
            "passed" => false,
            "message" => "The database does not answer at billing-db.example.com:5432."
          }
        ])
      end)

      reclaim_job_status(cluster, %{"conditions" => [%{"type" => "Failed", "status" => "True"}]})

      assert removed_pass() |> Map.take(["reason", "message"]) == %{
               "reason" => "DatabaseUnreachable",
               "message" =>
                 "The reclaim Job cannot reach the database outside the installation: The " <>
                   "database does not answer at billing-db.example.com:5432. The teardown waits, " <>
                   "and the reclaim Job runs again."
             }

      refute reclaim_job(cluster)
      refute_received {:finalizers, []}
    end

    test "says a reclaim Job failed when the database's check found it answering", %{
      cluster: cluster
    } do
      provisioned_to_remove(cluster)
      removed_pass()
      provisioning_finished(cluster, removal_job(cluster, :before_reclaim), schema_not_dropped())
      removed_pass()
      reclaim_job_status(cluster, %{"conditions" => [%{"type" => "Failed", "status" => "True"}]})

      assert %{"reason" => "ReclaimFailed"} = removed_pass()
    end

    # D-192: the administrator marked the database gone for good; nothing there is dropped, and
    # the passwords go once its EhosResource reports it, which the governance plane reads.
    test "drops nothing on a database marked gone, deletes the passwords and says so", %{
      cluster: cluster
    } do
      provisioned_to_remove(cluster)
      mock_settings_listing("shared", true)
      reported_gone(cluster)

      result = run(:reconcile, outside(deleting: true) |> reclaiming())

      assert_received {:finalizers, []}
      refute removal_job(cluster, :before_reclaim)
      refute reclaim_job(cluster)

      for role <- [:owner, :app] do
        refute fetch(cluster, "Secret", "ehos-data", data_secret(role))
      end

      assert [%{event_type: :Warning, reason: "DataLeft", message: message}] = result.events

      assert message ==
               "The installation's values mark shared gone for good: the schema " <>
                 "ehos_ledger_production and its roles there are left as they are. Each " <>
                 "password in ehos-data that a confirmed copy shows the deployment wrote is " <>
                 "deleted, and any other stays, as does one under an earlier name, if there is one."
    end

    # #1814: a binding whose check never passed wrote no password, so a Secret of its name in
    # ehos-data is not its own, and stays. Before D-198, `a` in `b-c` and `a-b` in `c` shared that
    # name, and a kept binding's was there.
    test "on a database marked gone, keeps the passwords in ehos-data that the binding did not write",
         %{cluster: cluster} do
      environment_object(cluster, "ephemeral")
      checked(cluster, "False", "reachable: The database does not answer.")
      run(:add, outside() |> reclaiming())
      flush_writes()
      for role <- [:owner, :app], do: put(cluster, unwritten_password(role))
      mock_settings_listing("shared", true)
      reported_gone(cluster)

      result = run(:reconcile, outside(deleting: true) |> reclaiming())

      assert_received {:finalizers, []}

      for role <- [:owner, :app] do
        assert %{"metadata" => %{"labels" => %{"ehos.empowered.house/environment" => "kept"}}} =
                 fetch(cluster, "Secret", "ehos-data", data_secret(role))
      end

      assert [%{reason: "DataLeft"}] = result.events
    end

    # A pass that stopped after it wrote a copy, marked pending, may not have replaced the Secret
    # of that name in ehos-data yet.
    test "on a database marked gone, keeps a password in ehos-data whose copy is pending",
         %{cluster: cluster} do
      provisioned_to_remove(cluster)

      update(cluster, "Secret", "ehos-env-production", @app_secret, fn copy ->
        put_in(copy, ["metadata", "annotations"], %{"ehos.empowered.house/pending" => "true"})
      end)

      put(cluster, unwritten_password(:app))
      mock_settings_listing("shared", true)
      reported_gone(cluster)

      run(:reconcile, outside(deleting: true) |> reclaiming())

      assert_received {:finalizers, []}
      refute fetch(cluster, "Secret", "ehos-data", data_secret(:owner))

      assert %{"metadata" => %{"labels" => %{"ehos.empowered.house/environment" => "kept"}}} =
               fetch(cluster, "Secret", "ehos-data", @data_app_secret)
    end

    # D-196: a binding made at another place than the entry gives keeps everything, and its
    # removal waits with the reason.
    test "drops nothing for a binding made at another place, and waits with ResourceMoved",
         %{cluster: cluster} do
      provisioned_to_remove(cluster)

      deleted =
        outside(deleting: true)
        |> reclaiming()
        |> put_in(["spec", "data", "location"], placed(host: "elsewhere.example.com"))

      run(:reconcile, deleted)

      assert_received {:status_applied, "ledger-production", status}

      assert %{"reason" => "ResourceMoved"} =
               Enum.find(status["conditions"], &(&1["type"] == "Removed"))

      refute_received {:finalizers, []}
      refute removal_job(cluster, :before_reclaim)
      assert fetch(cluster, "Secret", "ehos-data", @data_app_secret)
    end

    # D-196: a removal decided before the place was recorded says nothing of it: nothing is dropped
    # until the administrator writes the place, which the definition admits; then it goes on.
    test "drops nothing for a binding that does not say its place, until it is written",
         %{cluster: cluster} do
      provisioned_to_remove(cluster)

      run(:reconcile, deployment(deleting: true) |> reclaiming())

      assert_received {:status_applied, "ledger-production", status}

      assert Enum.find(status["conditions"], &(&1["type"] == "Removed"))
             |> Map.take(["reason", "message"]) == %{
               "reason" => "ResourceMoved",
               "message" =>
                 "The deployment does not say where EHOS made the data of " <>
                   "ehos_ledger_production: it was decided before EHOS recorded it, and the " <>
                   "installation's values list shared as a database outside the installation. " <>
                   "EHOS drops nothing there until the administrator of the cluster writes the " <>
                   "entry's place into the deployment's spec.data.location."
             }

      refute_received {:finalizers, []}
      refute removal_job(cluster, :before_reclaim)
      assert fetch(cluster, "Secret", "ehos-data", @data_app_secret)

      assert %{"reason" => "Reclaiming"} = removed_pass()
      assert removal_job(cluster, :before_reclaim)
    end

    # D-196: on a database marked gone, which drops nothing there, a binding made on an instance of
    # the same name keeps its passwords in ehos-data, which its roles there still use.
    test "on a database marked gone, keeps the passwords of a binding made on an instance",
         %{cluster: cluster} do
      provisioned_to_remove(cluster)
      mock_settings_listing("shared", true)
      reported_gone(cluster)

      deleted =
        outside(deleting: true)
        |> reclaiming()
        |> put_in(["spec", "data", "location"], %{"provider" => "cloudnativepg"})

      run(:reconcile, deleted)

      refute_received {:finalizers, []}

      for role <- [:owner, :app] do
        assert fetch(cluster, "Secret", "ehos-data", data_secret(role))
      end
    end

    test "waits on a database marked gone until its EhosResource reports it", %{
      cluster: cluster
    } do
      provisioned_to_remove(cluster)
      mock_settings_listing("shared", true)

      assert %{"reason" => "WaitingForGone"} = removed_pass()

      refute_received {:finalizers, []}
      refute removal_job(cluster, :before_reclaim)
      assert fetch(cluster, "Secret", "ehos-data", @data_app_secret)
    end

    test "keeps its data in a production environment", %{cluster: cluster} do
      environment_object(cluster, "production")
      checked(cluster)
      run(:add, outside() |> reclaiming())
      flush_writes()

      run(:modify, outside(deleting: true) |> reclaiming())

      assert_received {:finalizers, []}
      refute reclaim_job(cluster)
      refute_received {:wrote, _verb, {_kind, "ehos-data", _name}}
      assert fetch(cluster, "Secret", "ehos-data", @data_app_secret)
    end

    test "tells the provisioning Job that an earlier deployment had the data ready", %{
      cluster: cluster
    } do
      checked(cluster)

      run(:add, put_in(outside(), ["spec", "data", "ready"], true))

      assert %{"name" => "EHOS_DATA_READY", "value" => "true"} in job_env(
               provisioning_job(cluster)
             )
    end
  end

  defp job_env(job), do: hd(job["spec"]["template"]["spec"]["containers"])["env"]

  defp removal_name(phase, uid \\ "") do
    settings = external_settings()

    ProvisionJob.removal_name(
      @binding,
      settings.external_resources["shared"],
      settings,
      phase,
      uid
    )
  end

  defp removal_job(cluster, phase),
    do: fetch(cluster, "Job", "ehos-data", removal_name(phase))

  defp schema_not_dropped,
    do:
      ~s({"removed":false,"reason":"SchemaNotDropped","message":"The schema ehos_ledger_production is still there."})

  # A deployment in an ephemeral environment that asks its data dropped, provisioned on the
  # database outside.
  defp provisioned_to_remove(cluster) do
    environment_object(cluster, "ephemeral")
    checked(cluster)
    run(:add, outside() |> reclaiming())

    provisioning_finished(
      cluster,
      provisioning_job(cluster),
      ~s({"provisioned":true,"reason":"Provisioned","message":"Done."})
    )

    flush_writes()
  end

  # One pass of a deleted deployment that asks its data dropped, and the Removed condition it
  # wrote to the object.
  defp removed_pass(uid \\ nil) do
    deleted = outside(deleting: true) |> reclaiming()
    deleted = if uid, do: put_in(deleted, ["metadata", "uid"], uid), else: deleted
    run(:reconcile, deleted)

    receive do
      {:status_applied, "ledger-production", status} ->
        Enum.find(status["conditions"], &(&1["type"] == "Removed"))
    after
      0 -> flunk("no status written")
    end
  end

  # What the check's pass signed in with (#1720), which the provisioning Job is told.
  defp checked_with, do: %{"caDigest" => String.duplicate("c", 64), "role" => "ehos_managing"}

  # The EhosResource of the chart's database outside the installation, as the operator's check
  # left it (D-170).
  defp checked(
         cluster,
         status \\ "True",
         message \\ "Every line of the check passed.",
         generation \\ 1,
         checked_generation \\ nil
       ) do
    put(cluster, %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosResource",
      "metadata" => %{"name" => "shared", "namespace" => "ehos-system"},
      # What the chart wrote, the same entry as the operator's settings (mock_settings_listing/1).
      "spec" => %{
        "provider" => "external",
        "version" => 17,
        "host" => "billing-db.example.com",
        "port" => 5432,
        "database" => "apps",
        "ca" => "-----BEGIN CERTIFICATE-----\n",
        "addressRanges" => ["10.20.0.0/24"],
        "managingRoleSecret" => "billing-managing-role"
      },
      "status" => %{
        # The generation the Job checked, which the operator writes from its annotation.
        "observedGeneration" => checked_generation || generation,
        "checkedWith" => checked_with(),
        "conditions" => [
          %{
            "type" => "Fit",
            "status" => status,
            "reason" => if(status == "True", do: "Fit", else: "Unfit"),
            "message" => message,
            "observedGeneration" => generation
          }
        ]
      }
    })
  end

  defp data_secret(role), do: Binding.data_secret_name(@binding, role, external_settings())

  # A Secret of the binding's name in ehos-data that it did not write, labelled for another.
  defp unwritten_password(role) do
    kept = %{@binding | application: "ledger-production", environment: "kept"}
    put_in(kept_password(kept, role), ["metadata", "name"], data_secret(role))
  end

  # A role's password in ehos-data, as the operator wrote it for `binding` under `settings`.
  defp kept_password(binding, role, settings \\ external_settings()),
    do: Binding.password(binding, role, @stopped, "ehos-data", settings)

  # The operator's check of a database marked gone (D-192).
  defp reported_gone(cluster) do
    update(cluster, "EhosResource", "ehos-system", "shared", fn resource ->
      generation = get_in(resource, ["metadata", "generation"]) || 1

      resource
      |> put_in(["metadata", "generation"], generation)
      |> Map.put("status", %{
        "observedGeneration" => generation,
        "conditions" => [
          %{
            "type" => "Fit",
            "status" => "False",
            "reason" => "Gone",
            "message" => "The installation's values mark shared gone for good.",
            "observedGeneration" => generation
          }
        ]
      })
    end)
  end

  defp external_settings, do: SettingsMock.environment()

  defp provisioning_job(cluster) do
    [{_key, job}] =
      cluster
      |> Agent.get(& &1)
      |> Enum.filter(&match?({{"Job", "ehos-data", "ehos-provision-ledger-" <> _}, _job}, &1))

    job
  end

  # The provisioning Job finished, and its pod's log says `line` after the marker.
  defp provisioning_finished(cluster, job, line) do
    name = job["metadata"]["name"]

    update(cluster, "Job", "ehos-data", name, fn job ->
      Map.put(job, "status", %{"conditions" => [%{"type" => "Complete", "status" => "True"}]})
    end)

    put(cluster, %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{
        "name" => name <> "-abcde",
        "namespace" => "ehos-data",
        "labels" => %{"batch.kubernetes.io/job-name" => name}
      }
    })

    log = if String.starts_with?(line, "{"), do: "ehos-provision " <> line, else: line

    stub(KubeMock, :log, fn _conn, "ehos-data", _pod, _bytes ->
      {:ok, "starting\n" <> log <> "\n"}
    end)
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

        job =
          fetch(
            cluster,
            "Job",
            "ehos-env-production",
            Binding.job_name(@binding, settings(), @instance_uid)
          )

        assert job["spec"]["template"]["spec"]["priorityClassName"] == class, type

        job_succeeded(cluster)
        run(:reconcile, deployment())

        deployment = fetch(cluster, "Deployment", "ehos-env-production", "ledger")
        assert deployment["spec"]["template"]["spec"]["priorityClassName"] == class, type

        Agent.update(cluster, fn objects ->
          objects
          |> Map.delete({"Deployment", "ehos-env-production", "ledger"})
          |> Map.delete(
            {"Job", "ehos-env-production", Binding.job_name(@binding, settings(), @instance_uid)}
          )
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

      assert %{"name" => "EHOS_SEED_RUN", "value" => "true"} in seed["env"]

      assert %{"name" => "EHOS_SEED_RUN", "value" => "false"} in migrate["env"]

      assert seed["env"] --
               [
                 %{"name" => "EHOS_SEED_RUN", "value" => "true"},
                 %{"name" => "EHOS_SEED_PROFILE", "value" => "demo"}
               ] == migrate["env"] -- [%{"name" => "EHOS_SEED_RUN", "value" => "false"}]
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

      assert Base.decode64!(copy["data"]["uri"]) ==
               Binding.uri(@binding, :app, password, settings())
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

    # D-175: the rule admitting a utility service's callers follows the callers its spec names.
    @tag evidence: "D-175"
    test "of a utility service gets the rule admitting its callers, and loses it with the last one",
         %{cluster: cluster} do
      service =
        deployment(data: false)
        |> put_in(["spec", "kind"], "service")
        |> put_in(["spec", "serves"], [%{"name" => "http", "port" => 8080, "public" => false}])

      run(:add, put_in(service, ["spec", "callers"], ["office"]))

      rule = fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-callers-ledger")

      assert [%{"from" => [%{"podSelector" => %{"matchExpressions" => [office]}}]}] =
               rule["spec"]["ingress"]

      assert office["values"] == ["office"]
      refute fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-ingress-ledger")

      run(:modify, service)

      refute fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-callers-ledger")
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
      assert status(result)["grantsJob"] == Binding.job_name(@binding, settings(), @instance_uid)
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

    # D-185 (#1611): the callers of a utility service are the service agreements that hold now,
    # whichever spec is put back, and the stalled decision written again with others stays stalled.
    @tag evidence: "D-185"
    test "puts a utility service's spec back with the callers the spec names now", %{
      cluster: cluster
    } do
      service = fn generation, decision, image, callers, status ->
        generation(generation, image, status, [
          %{"name" => "http", "port" => 8080, "public" => false}
        ])
        |> put_in(["spec", "kind"], "service")
        |> put_in(["spec", "deployment"], decision)
        |> put_in(["spec", "callers"], callers)
      end

      admitted = fn ->
        rule = fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-callers-ledger")

        [%{"from" => [%{"podSelector" => %{"matchExpressions" => [callers]}}]}] =
          rule["spec"]["ingress"]

        callers["values"]
      end

      kept = service.(1, "decision-1", @old, ["office", "payroll"], %{})["spec"]

      # payroll's agreement was withdrawn during the rollout that stalls.
      run(:add, service.(2, "decision-2", @new, ["office"], %{"lastAvailable" => kept}))
      rolled_out(cluster, "2", :stalled)

      stalled =
        run(:reconcile, service.(2, "decision-2", @new, ["office"], %{"lastAvailable" => kept}))

      assert applied_image(cluster) == @old
      assert admitted.() == ["office"]
      assert status(stalled)["stalledDeployment"] == "decision-2"

      # office's agreement is withdrawn and billing's given while it is stalled.
      again = run(:reconcile, service.(3, "decision-2", @new, ["billing"], status(stalled)))

      assert applied_image(cluster) == @old
      assert admitted.() == ["billing"]
      assert status(again)["stalled"] == 3

      deployment = fetch(cluster, "Deployment", "ehos-env-production", "ledger")
      assert deployment["metadata"]["annotations"][Rollout.annotation()] == "3-restored"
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

      refute fetch(
               cluster,
               "Job",
               "ehos-env-production",
               Binding.job_name(@binding, settings(), @instance_uid)
             )

      assert fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-owner")
      assert fetch(cluster, "Database", "ehos-data", "shared-apps")["spec"]["schemas"] != []
    end

    # D-149: a new spec is applied only once the sessions on its binding are ended and the keeper
    # has had its time to end their connections.
    @tag evidence: "D-149"
    test "a new spec waits until its binding's sessions are ended, and the keeper has had its time",
         %{cluster: cluster} do
      granted(cluster)
      session_role(cluster, "ehos-s-cccccccccccccccccccc")
      id = "0b6b3a52-8d47-4d7e-a0a5-3c1d2b4e5f61"
      new = "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)

      next =
        deployment()
        |> put_in(["spec", "deployment"], id)
        |> put_in(["spec", "image"], new)

      result = run(:reconcile, next)

      assert %{"status" => "False", "reason" => "SessionsEnding"} = ready(result)
      refute image(cluster) == new
      role = fetch(cluster, "DatabaseRole", "ehos-data", "ehos-s-cccccccccccccccccccc")
      assert role["spec"]["login"] == false

      update(cluster, "DatabaseRole", "ehos-data", "ehos-s-cccccccccccccccccccc", fn role ->
        Map.put(role, "status", %{
          "applied" => true,
          "observedGeneration" => role["metadata"]["generation"]
        })
      end)

      result = run(:reconcile, next)

      assert %{"status" => "False", "reason" => "SessionsEnding"} = ready(result)
      assert %{"deployment" => ^id} = status(result)["sessionsEnded"]
      refute fetch(cluster, "DatabaseRole", "ehos-data", "ehos-s-cccccccccccccccccccc")
      refute image(cluster) == new

      given = DateTime.utc_now() |> DateTime.add(-20, :second) |> DateTime.to_iso8601()

      # A role made since, as for a session let through just before the spec changed, is ended
      # once the keeper has had its time, before the spec is applied.
      session_role(cluster, "ehos-s-dddddddddddddddddddd")
      held = put_in(next, ["status", "sessionsEnded"], %{"deployment" => id, "at" => given})
      result = run(:reconcile, held)

      assert %{"status" => "False", "reason" => "SessionsEnding"} = ready(result)
      refute image(cluster) == new

      Agent.update(
        cluster,
        &Map.delete(&1, {"DatabaseRole", "ehos-data", "ehos-s-dddddddddddddddddddd"})
      )

      # A role whose end is applied and whose object is being deleted, waiting for CloudNativePG to
      # drop it, holds the rollout only until the keeper has had its time from that deletion.
      deleting = fn seconds_ago ->
        session_role(cluster, "ehos-s-eeeeeeeeeeeeeeeeeeee", %{
          "login" => false,
          "inRoles" => [],
          "deletionTimestamp" =>
            DateTime.utc_now() |> DateTime.add(-seconds_ago, :second) |> DateTime.to_iso8601()
        })
      end

      deleting.(2)
      result = run(:reconcile, held)
      assert %{"status" => "False", "reason" => "SessionsEnding"} = ready(result)
      refute image(cluster) == new

      deleting.(60)

      result =
        run(
          :reconcile,
          put_in(next, ["status", "sessionsEnded"], %{"deployment" => id, "at" => given})
        )

      refute ready(result)["reason"] == "SessionsEnding"
      assert image(cluster) == new
    end

    # D-171, #1187: its binding's sessions end first, and a role that stays being deleted, because
    # it owns something, does not hold the removal.
    @tag evidence: "D-171"
    test "ends its binding's sessions first, and is let go once each end is applied and deleted",
         %{cluster: cluster} do
      granted(cluster)
      session_role(cluster, "ehos-s-aaaaaaaaaaaaaaaaaaaa")

      run(:modify, deployment(deleting: true))

      refute_received {:finalizers, []}
      role = fetch(cluster, "DatabaseRole", "ehos-data", "ehos-s-aaaaaaaaaaaaaaaaaaaa")
      assert role["spec"]["login"] == false
      assert role["spec"]["inRoles"] == []
      assert fetch(cluster, "Deployment", "ehos-env-production", "ledger")

      update(cluster, "DatabaseRole", "ehos-data", "ehos-s-aaaaaaaaaaaaaaaaaaaa", fn role ->
        Map.put(role, "status", %{
          "applied" => true,
          "observedGeneration" => role["metadata"]["generation"]
        })
      end)

      run(:modify, deployment(deleting: true))

      refute fetch(cluster, "DatabaseRole", "ehos-data", "ehos-s-aaaaaaaaaaaaaaaaaaaa")
      refute fetch(cluster, "Secret", "ehos-data", "ehos-role-ehos-s-aaaaaaaaaaaaaaaaaaaa")
      assert_received {:finalizers, []}
    end

    @tag evidence: "D-171"
    test "is let go while an ended session's role stays being deleted", %{cluster: cluster} do
      granted(cluster)

      session_role(cluster, "ehos-s-bbbbbbbbbbbbbbbbbbbb", %{
        "login" => false,
        "inRoles" => [],
        "deletionTimestamp" => "2026-11-13T10:00:00Z"
      })

      run(:modify, deployment(deleting: true))

      assert_received {:finalizers, []}
    end
  end

  # A session's role on the binding's schema, as the operator wrote it (D-171).
  defp image(cluster) do
    case fetch(cluster, "Deployment", "ehos-env-production", "ledger") do
      nil ->
        nil

      deployment ->
        get_in(deployment, ["spec", "template", "spec", "containers", Access.at(0), "image"])
    end
  end

  defp session_role(cluster, name, changes \\ %{}) do
    {deleting, spec} = Map.pop(changes, "deletionTimestamp")

    metadata = %{
      "name" => name,
      "namespace" => "ehos-data",
      "labels" => %{
        "app.kubernetes.io/managed-by" => "ehos-operator",
        "ehos.empowered.house/session" => name,
        "ehos.empowered.house/schema" => "ehos_ledger_production"
      }
    }

    metadata = if deleting, do: Map.put(metadata, "deletionTimestamp", deleting), else: metadata

    put(cluster, %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "DatabaseRole",
      "metadata" => metadata,
      "spec" =>
        Map.merge(
          %{
            "name" => String.replace(name, "-", "_"),
            "login" => true,
            "inRoles" => ["ehos_ledger_production_read"],
            "validUntil" => "2099-01-01T00:00:00Z"
          },
          spec
        )
    })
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

      # Then the runtime role's, and the two groups' (D-171), one a pass.
      for role <- ["app", "read", "write"] do
        run(:reconcile, deployment(deleting: true) |> reclaiming())
        refute fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-#{role}")
        refute_received {:finalizers, _}
      end

      run(:reconcile, deployment(deleting: true) |> reclaiming())
      assert_received {:finalizers, []}

      for role <- ["owner", "app"] do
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
      grants = Binding.job_name(@binding, settings(), @instance_uid)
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

      # The groups' objects go one a pass, with no Job (D-171).
      for _group <- [:read, :write, :done],
          do: run(:reconcile, deployment(deleting: true) |> reclaiming())

      refute reclaim_job(cluster)
      assert_received {:finalizers, []}
      refute fetch(cluster, "Secret", "ehos-data", "ehos-role-ehos-ledger-production-owner")
      refute fetch(cluster, "DatabaseRole", "ehos-data", "ehos-ledger-production-write")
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

    test "makes each role and group labelled to be dropped with it", %{cluster: cluster} do
      granted(cluster, reclaiming: true)
      {key, value} = Binding.reclaim_label()

      for role <- [:owner, :app, :read, :write] do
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

    # D-171: a group made without the label holds the reclaim as a role does.
    test "keeps the data, changing nothing, when a group was not made to be dropped", %{
      cluster: cluster
    } do
      granted(cluster, reclaiming: true)
      environment_object(cluster, "ephemeral")

      update(
        cluster,
        "DatabaseRole",
        "ehos-data",
        "ehos-ledger-production-write",
        &update_in(&1, ["metadata", "labels"], fn l ->
          Map.delete(l, "ehos.empowered.house/reclaim")
        end)
      )

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          run(:modify, deployment(deleting: true) |> reclaiming())
        end)

      assert log =~ "DatabaseRole ehos-ledger-production-write was not made to be dropped"
      refute_received {:finalizers, _}
      refute reclaim_job(cluster)
      assert fetch(cluster, "Database", "ehos-data", "shared-apps")["spec"]["schemas"] != []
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
      name = Binding.job_name(@binding, settings(), @instance_uid)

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
      mock_every_list({:error, :timeout})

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

      refute fetch(
               cluster,
               "Job",
               "ehos-env-production",
               Binding.job_name(@binding, settings(), @instance_uid)
             )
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

      assert status(result)["grantsJob"] == Binding.job_name(@binding, settings(), @instance_uid)

      # The Job's TTL deletes it; the status remembers it succeeded.
      Agent.update(
        cluster,
        &Map.delete(
          &1,
          {"Job", "ehos-env-production", Binding.job_name(@binding, settings(), @instance_uid)}
        )
      )

      flush()

      granted =
        put_in(deployment(), ["status"], %{
          "grantsJob" => Binding.job_name(@binding, settings(), @instance_uid)
        })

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
      name = Binding.job_name(@binding, settings(), @instance_uid)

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
      name = Binding.job_name(@binding, settings(), @instance_uid)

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

  # D-206 (#1969): a bus proxy per application and environment, in ehos-bus, with its own NATS user,
  # put in force before the workload's pods start and narrowed once no old pod runs.
  describe "a bus proxy (D-206, #1969)" do
    @describetag evidence: "D-206"

    @entry "ledger.entry_posted.v1"
    @closed "ledger.period_closed.v1"
    @nats_labels %{"app.kubernetes.io/component" => "nats"}

    setup %{cluster: cluster} do
      keys = Keys.new()
      %{cert: ca} = :public_key.pkix_test_root_cert(~c"EHOS test CA", [])

      put(cluster, Keys.secret(keys, "ehos-system"))

      put(cluster, %{
        "apiVersion" => "v1",
        "kind" => "ConfigMap",
        "metadata" => %{"name" => "ehos-nats-ca", "namespace" => "ehos-system"},
        "data" => %{"ca.crt" => :public_key.pem_encode([{:Certificate, ca, :not_encrypted}])}
      })

      put(cluster, %{
        "apiVersion" => "ehos.empowered.house/v1alpha1",
        "kind" => "EhosEnvironment",
        "metadata" => %{
          "name" => "production",
          "namespace" => "ehos-system",
          "uid" => @environment_uid
        },
        "spec" => %{"type" => "production"},
        "status" => %{}
      })

      stub(SettingsMock, :nats, fn -> Ehos.NatsSettings.settings() end)

      stub(SettingsMock, :environment, fn ->
        %{
          settings()
          | events: %{
              "namespace" => "ehos-system",
              "podLabels" => @nats_labels,
              "ports" => [%{"port" => 4222, "protocol" => "TCP"}]
            }
        }
      end)

      test = self()

      stub(KubeMock, :apply_status_as, fn _conn, object, "ehos-operator-revocations" ->
        send(test, {:revoked, object["status"]["eventsRevokedUsers"]})

        update(cluster, "EhosEnvironment", "ehos-system", "production", fn environment ->
          put_in(
            environment,
            ["status", "eventsRevokedUsers"],
            object["status"]["eventsRevokedUsers"]
          )
        end)
      end)

      # The server does not hold the account yet: a revocation is recorded, and pushed with it.
      stub(ConnectorMock, :request, fn _connection, "$SYS.REQ.ACCOUNT." <> _lookup, "", 5_000 ->
        {:ok, ""}
      end)

      %{keys: keys, account: Keys.account(keys, @environment_uid)}
    end

    # The proxy's configuration made to hold `held`, as earlier passes may have left it.
    defp held_by_proxy(cluster, held) do
      nats = bus_config(cluster)["nats"]
      names = %{application: "ledger", environment: "production"}

      config =
        BusProxy.config(names, held, %{
          url: nats["url"],
          ca: nats["ca"],
          jwt: nats["jwt"],
          seed: nats["seed"]
        })

      update(cluster, "Secret", "ehos-bus", BusProxy.name(names), fn secret ->
        put_in(secret, ["data", "config.json"], Base.encode64(config))
      end)
    end

    # The proxy's user issued again `days` ago, with the rights its configuration holds.
    defp aged_user(cluster, account, days) do
      config = bus_config(cluster)
      held = BusProxy.held_of("ledger", config)
      issued = DateTime.add(DateTime.utc_now(), -days * 24 * 3600)

      user =
        Users.issue(account, "ehos-bus-proxy:production/ledger", BusProxy.rights(held), issued)

      aged =
        config
        |> put_in(["nats", "jwt"], user.jwt)
        |> put_in(["nats", "seed"], user.seed)
        |> Jason.encode!()

      update(
        cluster,
        "Secret",
        "ehos-bus",
        BusProxy.name(%{application: "ledger", environment: "production"}),
        &put_in(&1, ["data", "config.json"], Base.encode64(aged))
      )

      bus_user(cluster)["sub"]
    end

    # More names of ledger's own than one version may hold.
    defp many_names do
      %{version: version} = BusProxy.max_rights()
      names_of(div(version, 243) + 1, "e")
    end

    # `count` names of ledger's own of 240 bytes, marked with `tag`.
    defp names_of(count, tag) do
      for n <- 1..count do
        head = "ledger.#{tag}#{n}_"
        %{"name" => head <> String.duplicate("x", 237 - byte_size(head)) <> ".v1", "fields" => []}
      end
    end

    defp publishing(resource, publications),
      do: put_in(resource, ["spec", "publishes"], publications)

    defp bus(cluster, kind) do
      fetch(
        cluster,
        kind,
        "ehos-bus",
        BusProxy.name(%{application: "ledger", environment: "production"})
      )
    end

    defp bus_config(cluster) do
      {:ok, json} = BusProxy.config_of(bus(cluster, "Secret"))
      Jason.decode!(json)
    end

    defp bus_user(cluster) do
      {:ok, claims} = NatsJwt.verify(bus_config(cluster)["nats"]["jwt"])
      claims
    end

    # What the proxy's Deployment controller reports once the pod of its current configuration is
    # available and no other runs.
    defp bus_rolled_out(cluster) do
      put(cluster, %{
        "apiVersion" => "v1",
        "kind" => "Pod",
        "metadata" => %{
          "name" => "bus-proxy-1",
          "namespace" => "ehos-bus",
          "labels" => BusProxy.selector(%{application: "ledger", environment: "production"})
        },
        "status" => %{"phase" => "Running"}
      })

      update(
        cluster,
        "Deployment",
        "ehos-bus",
        BusProxy.name(%{application: "ledger", environment: "production"}),
        fn proxy ->
          Map.put(proxy, "status", %{
            "observedGeneration" => proxy["metadata"]["generation"],
            "replicas" => 1,
            "updatedReplicas" => 1,
            "availableReplicas" => 1
          })
        end
      )
    end

    defp workload_env(cluster) do
      fetch(cluster, "Deployment", "ehos-env-production", "ledger")
      |> get_in(["spec", "template", "spec", "containers"])
      |> hd()
      |> Map.fetch!("env")
      |> Map.new(&{&1["name"], &1["value"]})
    end

    test "is made before the workload, with its user, the rule to it and its address given", %{
      cluster: cluster,
      account: account
    } do
      run(:add, publishing(generation(1, @old), [%{"name" => @entry, "fields" => ["amount"]}]))

      for kind <- ["Secret", "Service", "NetworkPolicy", "Deployment"] do
        assert bus(cluster, kind), "the proxy's #{kind}"
      end

      writes = for {:wrote, :apply, {kind, namespace, _name}} <- flushed(), do: {kind, namespace}

      proxy = Enum.find_index(writes, &(&1 == {"Deployment", "ehos-bus"}))
      workload = Enum.find_index(writes, &(&1 == {"Deployment", "ehos-env-production"}))
      assert is_integer(proxy) and is_integer(workload)
      assert proxy < workload

      config = bus_config(cluster)
      assert config["publishes"] == [%{"name" => @entry, "fields" => ["amount"]}]
      assert config["nats"]["url"] == "tls://ehos-nats.ehos-system.svc.cluster.local:4222"

      user = bus_user(cluster)
      assert user["iss"] == Nkey.public_key(account)
      assert user["nats"]["pub"] == %{"allow" => [@entry]}
      assert user["nats"]["sub"] == %{"allow" => ["_INBOX.#{user["sub"]}.>"]}

      assert fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-bus-ledger")

      assert workload_env(cluster)["EHOS_BUS_URL"] ==
               BusProxy.url(%{application: "ledger", environment: "production"})

      assert %{"status" => "True"} =
               ready(
                 run(
                   :reconcile,
                   publishing(generation(1, @old), [%{"name" => @entry, "fields" => ["amount"]}])
                 )
               )
    end

    test "keeps its user, and so its pods, on a pass that changes nothing", %{cluster: cluster} do
      resource = publishing(generation(1, @old), [%{"name" => @entry, "fields" => ["amount"]}])
      run(:add, resource)
      before = bus(cluster, "Deployment")["spec"]["template"]["metadata"]["annotations"]

      run(:reconcile, resource)

      assert bus(cluster, "Deployment")["spec"]["template"]["metadata"]["annotations"] == before
    end

    test "holds both versions while old pods may run, then narrows, revoking the wider user", %{
      cluster: cluster
    } do
      v1 =
        publishing(generation(1, @old), [
          %{"name" => @entry, "fields" => ["amount", "memo"]},
          %{"name" => @closed, "fields" => []}
        ])

      run(:add, v1)
      wide = bus_user(cluster)

      v2 =
        publishing(generation(2, @new, %{"lastAvailable" => v1["spec"]}), [
          %{"name" => @entry, "fields" => ["amount"]}
        ])

      # The Deployment still runs version 1's pods.
      run(:modify, v2)

      assert bus_config(cluster)["publishes"] == [
               %{"name" => @entry, "fields" => ["amount"]},
               %{"name" => @entry, "fields" => ["amount", "memo"]},
               %{"name" => @closed, "fields" => []}
             ]

      assert bus_user(cluster)["sub"] == wide["sub"]
      refute_received {:revoked, _users}

      rolled_out(cluster, "2", :complete)
      serving_pod(cluster, @new)
      run(:reconcile, v2)

      assert bus_config(cluster)["publishes"] == [%{"name" => @entry, "fields" => ["amount"]}]
      narrow = bus_user(cluster)
      assert narrow["nats"]["pub"] == %{"allow" => [@entry]}
      refute narrow["sub"] == wide["sub"]

      bus_rolled_out(cluster)
      run(:reconcile, v2)
      assert_received {:revoked, [%{"user" => user}]}
      assert user == wide["sub"]
    end

    test "stays wide while an old pod is still terminating", %{cluster: cluster} do
      v1 = publishing(generation(1, @old), [%{"name" => @closed, "fields" => []}])
      run(:add, v1)

      v2 =
        publishing(generation(2, @new, %{"lastAvailable" => v1["spec"]}), [
          %{"name" => @entry, "fields" => []}
        ])

      rolled_out(cluster, "2", :complete)
      serving_pod(cluster, @new)

      put(cluster, %{
        "apiVersion" => "v1",
        "kind" => "Pod",
        "metadata" => %{
          "name" => "ledger-0",
          "namespace" => "ehos-env-production",
          "deletionTimestamp" => "2026-11-29T12:00:00Z",
          "labels" => %{
            "ehos.empowered.house/application" => "ledger",
            "app.kubernetes.io/component" => "workload"
          }
        }
      })

      run(:reconcile, v2)

      assert Enum.map(bus_config(cluster)["publishes"], & &1["name"]) == [@entry, @closed]
    end

    # The last available spec moves to the new one once its pods serve, while an old pod may
    # still be terminating: the proxy keeps what it held until that pod is gone.
    test "stays wide on a later pass that finds the new spec last available, while an old pod terminates",
         %{cluster: cluster} do
      v1 = publishing(generation(1, @old), [%{"name" => @closed, "fields" => []}])
      run(:add, v1)

      v2 =
        publishing(generation(2, @new, %{"lastAvailable" => v1["spec"]}), [
          %{"name" => @entry, "fields" => []}
        ])

      run(:modify, v2)
      wide = bus_user(cluster)["sub"]
      rolled_out(cluster, "2", :complete)
      serving_pod(cluster, @new)
      flushed()

      put(cluster, %{
        "apiVersion" => "v1",
        "kind" => "Pod",
        "metadata" => %{
          "name" => "ledger-0",
          "namespace" => "ehos-env-production",
          "deletionTimestamp" => "2026-11-29T12:00:00Z",
          "labels" => %{
            "ehos.empowered.house/application" => "ledger",
            "app.kubernetes.io/component" => "workload"
          }
        }
      })

      run(:reconcile, put_in(v2, ["status", "lastAvailable"], v2["spec"]))

      assert Enum.map(bus_config(cluster)["publishes"], & &1["name"]) == [@entry, @closed]
      assert bus_user(cluster)["sub"] == wide
      refute_received {:revoked, _users}
    end

    # A user left valid at a widening would keep, after a later narrowing, what that takes away.
    test "revokes the user it replaces when the rights widen too", %{cluster: cluster} do
      run(:add, publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}]))
      narrow = bus_user(cluster)["sub"]

      run(
        :modify,
        publishing(generation(2, @new), [
          %{"name" => @entry, "fields" => []},
          %{"name" => @closed, "fields" => []}
        ])
      )

      assert bus_user(cluster)["nats"]["pub"] == %{"allow" => [@entry, @closed]}
      # The old user serves until the proxy's new pod does, so the bus is not interrupted.
      refute_received {:revoked, _users}

      bus_rolled_out(cluster)

      run(
        :reconcile,
        publishing(generation(2, @new), [
          %{"name" => @entry, "fields" => []},
          %{"name" => @closed, "fields" => []}
        ])
      )

      assert_received {:revoked, [%{"user" => ^narrow}]}
      assert BusProxy.retired_of(bus(cluster, "Secret")) == []
    end

    test "stays while an old pod terminates, though the new spec uses no events", %{
      cluster: cluster
    } do
      v1 = publishing(generation(1, @old), [%{"name" => @closed, "fields" => []}])
      run(:add, v1)
      v2 = generation(2, @new, %{"lastAvailable" => v1["spec"]})
      run(:modify, v2)
      rolled_out(cluster, "2", :complete)
      serving_pod(cluster, @new)

      put(cluster, %{
        "apiVersion" => "v1",
        "kind" => "Pod",
        "metadata" => %{
          "name" => "ledger-0",
          "namespace" => "ehos-env-production",
          "deletionTimestamp" => "2026-11-29T12:00:00Z",
          "labels" => %{
            "ehos.empowered.house/application" => "ledger",
            "app.kubernetes.io/component" => "workload"
          }
        }
      })

      run(:reconcile, put_in(v2, ["status", "lastAvailable"], v2["spec"]))

      assert Enum.map(bus_config(cluster)["publishes"], & &1["name"]) == [@closed]
      assert fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-bus-ledger")
    end

    # Only the operator writes there, but what it signs comes from a spec, never from the Secret.
    test "signs no right its configuration names that no spec gives", %{cluster: cluster} do
      v1 = publishing(generation(1, @old), [%{"name" => @closed, "fields" => []}])
      run(:add, v1)
      name = BusProxy.name(%{application: "ledger", environment: "production"})

      update(cluster, "Secret", "ehos-bus", name, fn secret ->
        {:ok, json} = BusProxy.config_of(secret)

        forged =
          json
          |> Jason.decode!()
          |> Map.put("publishes", [%{"name" => ">", "fields" => []}])
          |> Map.put("consumers", [
            %{
              "consumer" => "ledger.x:inbox:y",
              "name" => "billing.a.v1",
              "stream" => "billing",
              "durable" => ">"
            }
          ])
          |> Jason.encode!()

        put_in(secret, ["data", "config.json"], Base.encode64(forged))
      end)

      run(
        :modify,
        publishing(generation(2, @new, %{"lastAvailable" => v1["spec"]}), [
          %{"name" => @entry, "fields" => []}
        ])
      )

      # A configuration that names one right no spec could give holds nothing of its own.
      assert bus_user(cluster)["nats"]["pub"] == %{"allow" => [@entry, @closed]}
    end

    test "replaces its user though the account revokes as many as it keeps, and says the old one still works",
         %{
           cluster: cluster
         } do
      run(
        :add,
        publishing(generation(1, @old), [
          %{"name" => @entry, "fields" => []},
          %{"name" => @closed, "fields" => []}
        ])
      )

      old = bus_user(cluster)["sub"]
      at = DateTime.to_unix(DateTime.utc_now())

      update(cluster, "EhosEnvironment", "ehos-system", "production", fn environment ->
        put_in(
          environment,
          ["status", "eventsRevokedUsers"],
          for(n <- 1..1000, do: %{"user" => "U#{n}", "at" => at})
        )
      end)

      rolled_out(cluster, "1", :complete)
      serving_pod(cluster, @old)
      narrowed = publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}])
      run(:modify, narrowed)
      bus_rolled_out(cluster)

      # Applied, with its new user, and Ready says that the user it replaced still works.
      assert %{"status" => "False", "reason" => "UsersNotRevoked"} =
               ready(run(:reconcile, narrowed))

      assert bus_user(cluster)["nats"]["pub"] == %{"allow" => [@entry]}
      assert fetch(cluster, "Deployment", "ehos-env-production", "ledger")
      assert [{^old, _at}] = BusProxy.retired_of(bus(cluster, "Secret"))
    end

    test "revokes the user it replaced only once the old proxy pod is gone", %{cluster: cluster} do
      run(:add, publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}]))
      old = bus_user(cluster)["sub"]

      wider =
        publishing(generation(2, @new), [
          %{"name" => @entry, "fields" => []},
          %{"name" => @closed, "fields" => []}
        ])

      run(:modify, wider)
      bus_rolled_out(cluster)

      put(cluster, %{
        "apiVersion" => "v1",
        "kind" => "Pod",
        "metadata" => %{
          "name" => "bus-proxy-0",
          "namespace" => "ehos-bus",
          "deletionTimestamp" => "2026-11-29T12:00:00Z",
          "labels" => BusProxy.selector(%{application: "ledger", environment: "production"})
        },
        "status" => %{"phase" => "Running"}
      })

      run(:reconcile, wider)
      refute_received {:revoked, _users}

      remove(cluster, "Pod", "ehos-bus", "bus-proxy-0")
      run(:reconcile, wider)
      assert_received {:revoked, [%{"user" => ^old}]}
    end

    test "revokes the users its configuration names as replaced, though it cannot read the rest",
         %{
           cluster: cluster
         } do
      run(:add, publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}]))
      old = bus_user(cluster)["sub"]

      run(
        :modify,
        publishing(generation(2, @new), [
          %{"name" => @entry, "fields" => []},
          %{"name" => @closed, "fields" => []}
        ])
      )

      name = BusProxy.name(%{application: "ledger", environment: "production"})

      update(cluster, "Secret", "ehos-bus", name, fn secret ->
        put_in(secret, ["data", "config.json"], Base.encode64("not json"))
      end)

      run(
        :modify,
        publishing(deployment(deleting: true, data: false), [%{"name" => @entry, "fields" => []}])
      )

      refute bus(cluster, "Deployment")
      assert_received {:revoked, [%{"user" => ^old}]}
    end

    test "fetches only its own durable consumers", %{cluster: cluster} do
      subscriber =
        put_in(generation(1, @old), ["spec", "subscribes"], [
          %{"name" => "billing.invoice_issued.v1", "consumers" => ["ledger.books:inbox:invoices"]}
        ])

      run(:add, subscriber)

      durable =
        Streams.consumer_name(
          "ledger",
          "billing.invoice_issued.v1",
          "ledger.books:inbox:invoices"
        )

      assert bus_user(cluster)["nats"]["pub"] == %{
               "allow" => [
                 "$JS.ACK.billing.#{durable}.>",
                 "$JS.API.CONSUMER.MSG.NEXT.billing.#{durable}"
               ]
             }

      assert bus_config(cluster)["consumers"] == [
               %{
                 "consumer" => "ledger.books:inbox:invoices",
                 "name" => "billing.invoice_issued.v1",
                 "stream" => "billing",
                 "durable" => durable
               }
             ]
    end

    test "goes, revoking its user, once the deployment neither publishes nor subscribes", %{
      cluster: cluster
    } do
      run(:add, publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}]))
      user = bus_user(cluster)["sub"]

      # Kept while version 1's pods may run, then gone once only version 2's do.
      run(:modify, generation(2, @new))
      assert bus(cluster, "Deployment")
      rolled_out(cluster, "2", :complete)
      serving_pod(cluster, @new)
      run(:reconcile, generation(2, @new))

      for kind <- ["Secret", "Service", "NetworkPolicy", "Deployment"] do
        refute bus(cluster, kind), "the proxy's #{kind} is left"
      end

      refute fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-bus-ledger")
      refute Map.has_key?(workload_env(cluster), "EHOS_BUS_URL")
      assert_received {:revoked, [%{"user" => ^user}]}
    end

    test "goes with a deleted deployment, revoking its user", %{cluster: cluster} do
      run(:add, publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}]))
      user = bus_user(cluster)["sub"]

      run(
        :modify,
        publishing(deployment(deleting: true, data: false), [%{"name" => @entry, "fields" => []}])
      )

      for kind <- ["Secret", "Service", "NetworkPolicy", "Deployment"] do
        refute bus(cluster, kind), "the proxy's #{kind} is left"
      end

      assert_received {:revoked, [%{"user" => ^user}]}
    end

    test "issues its user again once it was revoked, as after a pass that stopped", %{
      cluster: cluster
    } do
      resource = publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}])
      run(:add, resource)
      user = bus_user(cluster)["sub"]

      update(cluster, "EhosEnvironment", "ehos-system", "production", fn environment ->
        put_in(environment, ["status", "eventsRevokedUsers"], [
          %{"user" => user, "at" => DateTime.to_unix(DateTime.utc_now())}
        ])
      end)

      run(:reconcile, resource)
      refute bus_user(cluster)["sub"] == user
      flushed()

      # Revoked again once the new pod serves, so a revocation that NATS never took is pushed.
      bus_rolled_out(cluster)
      run(:reconcile, resource)
      assert_received {:revoked, [%{"user" => ^user}]}
    end

    test "narrows once the old pods are gone, though one that ended is still listed", %{
      cluster: cluster
    } do
      v1 = publishing(generation(1, @old), [%{"name" => @closed, "fields" => []}])
      run(:add, v1)

      v2 =
        publishing(generation(2, @new, %{"lastAvailable" => v1["spec"]}), [
          %{"name" => @entry, "fields" => []}
        ])

      rolled_out(cluster, "2", :complete)
      serving_pod(cluster, @new)

      put(cluster, %{
        "apiVersion" => "v1",
        "kind" => "Pod",
        "metadata" => %{
          "name" => "ledger-evicted",
          "namespace" => "ehos-env-production",
          "labels" => %{
            "ehos.empowered.house/application" => "ledger",
            "app.kubernetes.io/component" => "workload"
          }
        },
        "status" => %{"phase" => "Failed", "reason" => "Evicted"}
      })

      run(:reconcile, v2)

      assert Enum.map(bus_config(cluster)["publishes"], & &1["name"]) == [@entry]
    end

    test "goes with a deleted deployment though its account revokes as many users as it keeps", %{
      cluster: cluster
    } do
      run(:add, publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}]))
      at = DateTime.to_unix(DateTime.utc_now())

      update(cluster, "EhosEnvironment", "ehos-system", "production", fn environment ->
        put_in(
          environment,
          ["status", "eventsRevokedUsers"],
          for(n <- 1..1000, do: %{"user" => "U#{n}", "at" => at})
        )
      end)

      result =
        run(
          :modify,
          publishing(deployment(deleting: true, data: false), [
            %{"name" => @entry, "fields" => []}
          ])
        )

      refute bus(cluster, "Deployment")
      refute bus(cluster, "Secret")
      assert result.halted
    end

    test "goes, revoking its user, once a stalled spec is put back that uses no events", %{
      cluster: cluster
    } do
      kept = generation(1, @old)["spec"]

      stalled =
        publishing(generation(2, @new, %{"lastAvailable" => kept}), [
          %{"name" => @entry, "fields" => []}
        ])

      run(:add, stalled)
      user = bus_user(cluster)["sub"]
      rolled_out(cluster, "2", :stalled)
      result = run(:reconcile, stalled)

      # The spec put back runs, and once its rollout is complete the proxy holds nothing.
      rolled_out(cluster, "2-restored", :complete)
      serving_pod(cluster, @old)
      run(:reconcile, put_in(stalled, ["status"], status(result)))

      refute bus(cluster, "Deployment")
      refute bus(cluster, "Secret")
      refute fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-bus-ledger")
      assert_received {:revoked, [%{"user" => ^user}]}
    end

    test "goes with its deployment though its configuration cannot be read", %{cluster: cluster} do
      run(:add, publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}]))

      update(
        cluster,
        "Secret",
        "ehos-bus",
        BusProxy.name(%{application: "ledger", environment: "production"}),
        fn secret ->
          put_in(secret, ["data", "config.json"], Base.encode64("not json"))
        end
      )

      run(
        :modify,
        publishing(deployment(deleting: true, data: false), [%{"name" => @entry, "fields" => []}])
      )

      refute bus(cluster, "Deployment")
      refute bus(cluster, "Secret")
      refute_received {:revoked, _users}
    end

    test "goes with a deleted deployment whose environment is gone, with its account", %{
      cluster: cluster
    } do
      run(:add, publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}]))
      remove(cluster, "EhosEnvironment", "ehos-system", "production")

      run(
        :modify,
        publishing(deployment(deleting: true, data: false), [%{"name" => @entry, "fields" => []}])
      )

      refute bus(cluster, "Deployment")
      refute_received {:revoked, _users}
    end

    test "stays when its user cannot be revoked, and says why", %{cluster: cluster} do
      v1 =
        publishing(generation(1, @old), [
          %{"name" => @entry, "fields" => []},
          %{"name" => @closed, "fields" => []}
        ])

      run(:add, v1)
      rolled_out(cluster, "1", :complete)
      serving_pod(cluster, @old)
      stub(KubeMock, :apply_status_as, fn _conn, _object, _manager -> {:error, :timeout} end)

      # The narrower user serves at once; the wider one waits to be revoked, and says so.
      narrowed = publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}])
      run(:modify, narrowed)
      assert bus_user(cluster)["nats"]["pub"] == %{"allow" => [@entry]}
      bus_rolled_out(cluster)

      assert %{"status" => "False", "reason" => "BusProxyNotApplied"} =
               ready(run(:reconcile, narrowed))

      assert BusProxy.retired_of(bus(cluster, "Secret")) != []

      deleted =
        publishing(deployment(deleting: true, data: false), [%{"name" => @entry, "fields" => []}])

      run(:modify, deleted)

      assert bus(cluster, "Deployment")
    end

    test "waits while the NATS keys or the workload's pods cannot be read", %{cluster: cluster} do
      keys = fetch(cluster, "Secret", "ehos-system", "ehos-nats-keys")
      remove(cluster, "Secret", "ehos-system", "ehos-nats-keys")
      resource = publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}])

      assert %{"status" => "False", "reason" => "BusProxyNotApplied", "message" => keys_message} =
               ready(run(:add, resource))

      assert keys_message =~ "ehos-nats-keys"

      put(cluster, keys)

      stub(KubeMock, :list, fn
        _conn, _api, "Pod", _namespace, _labels -> {:error, :timeout}
        _conn, _api, kind, namespace, labels -> {:ok, listed(cluster, kind, namespace, labels)}
      end)

      assert %{"status" => "False", "reason" => "BusProxyNotApplied", "message" => message} =
               ready(run(:reconcile, resource))

      assert message == "the Kubernetes API did not answer in time"
    end

    # Another replica's clock may run ahead: a replaced user issued after this node's now is kept,
    # and revoked at its issue.
    test "keeps a replaced user issued ahead of its clock, and revokes it at its issue", %{
      cluster: cluster
    } do
      resource = publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}])
      run(:add, resource)
      ahead = DateTime.to_unix(DateTime.utc_now()) + 60
      name = BusProxy.name(%{application: "ledger", environment: "production"})

      update(cluster, "Secret", "ehos-bus", name, fn secret ->
        put_in(
          secret,
          ["metadata", "annotations", "ehos.empowered.house/retired-users"],
          Jason.encode!([%{"user" => "UAHEAD", "issuedAt" => ahead}])
        )
      end)

      run(:reconcile, resource)
      assert BusProxy.retired_of(bus(cluster, "Secret")) == [{"UAHEAD", ahead}]

      bus_rolled_out(cluster)
      run(:reconcile, resource)
      assert_received {:revoked, [%{"user" => "UAHEAD", "at" => ^ahead}]}
    end

    test "waits for its environment's object", %{cluster: cluster} do
      remove(cluster, "EhosEnvironment", "ehos-system", "production")

      result = run(:add, publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}]))

      assert %{"status" => "False", "reason" => "BusProxyNotApplied"} = ready(result)
      refute bus(cluster, "Deployment")
    end

    test "says so when its configuration cannot be read from the cluster", %{cluster: cluster} do
      stub(KubeMock, :get, fn
        _conn, _api, "Secret", "ehos-bus", _name -> {:error, :timeout}
        _conn, _api, kind, namespace, name -> found(fetch(cluster, kind, namespace, name))
      end)

      result = run(:add, publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}]))

      assert %{"status" => "False", "reason" => "BusProxyNotApplied"} = ready(result)
    end

    # #2001: NATS takes a user's JWT up to the control line the chart sets, so one version may hold
    # a quarter of what a proxy may.
    test "is refused for a version that holds more than one may, before its pods start", %{
      cluster: cluster
    } do
      result = run(:add, publishing(generation(1, @old), many_names()))

      assert %{"status" => "False", "reason" => "EventsTooMany", "message" => message} =
               ready(result)

      assert message =~ "one version may take"
      refute bus(cluster, "Deployment")
      refute fetch(cluster, "Deployment", "ehos-env-production", "ledger")
    end

    test "keeps the version in force and its proxy when a larger one is refused", %{
      cluster: cluster
    } do
      v1 = publishing(generation(1, @old), [%{"name" => @entry, "fields" => ["amount"]}])
      run(:add, v1)
      user = bus_user(cluster)

      v2 =
        publishing(generation(2, @new, %{"lastAvailable" => v1["spec"]}), many_names())

      assert %{"status" => "False", "reason" => "EventsTooMany"} = ready(run(:modify, v2))
      assert bus_config(cluster)["publishes"] == [%{"name" => @entry, "fields" => ["amount"]}]
      assert bus_user(cluster)["sub"] == user["sub"]

      assert hd(
               fetch(cluster, "Deployment", "ehos-env-production", "ledger")["spec"]["template"][
                 "spec"
               ]["containers"]
             )["image"] == @old
    end

    test "drops what it held for versions with no pod left, so a refused union clears", %{
      cluster: cluster
    } do
      v1 = publishing(generation(1, @old), [%{"name" => @entry, "fields" => ["amount"]}])
      run(:add, v1)
      rolled_out(cluster, "1", :complete)
      serving_pod(cluster, @old)

      # What earlier rollouts left the proxy holding: more than a proxy may hold with anything new.
      %{all: all} = BusProxy.max_rights()
      left = %{"publishes" => names_of(div(all, 243) - 10, "old")}
      {:ok, wide} = BusProxy.held("ledger", [v1["spec"], left])
      held_by_proxy(cluster, wide)

      # Only version 1's pods run, the last available version's: version 2 is applied, holding its
      # names and version 1's alone.
      v2 =
        publishing(
          generation(2, @new, %{"lastAvailable" => v1["spec"], "lastAvailableFrom" => "1"}),
          names_of(40, "new")
        )

      run(:modify, v2)
      held = Enum.map(bus_config(cluster)["publishes"], & &1["name"])
      assert @entry in held
      assert Enum.any?(held, &String.contains?(&1, "new"))
      refute Enum.any?(held, &String.contains?(&1, "old"))

      # Version 2's workload is applied: the Deployment is made for its generation.
      deployment = fetch(cluster, "Deployment", "ehos-env-production", "ledger")
      assert "2" in Map.values(deployment["metadata"]["annotations"])
    end

    # `lastAvailable` can lag a version whose pods run, one that completed before a pass saw it: the
    # proxy keeps what it held, which has that version's names.
    test "keeps what it held while the pods run a version lastAvailable does not name", %{
      cluster: cluster
    } do
      v1 = publishing(generation(1, @old), [%{"name" => @entry, "fields" => ["amount"]}])
      run(:add, v1)
      rolled_out(cluster, "1", :complete)
      serving_pod(cluster, @old)

      {:ok, wide} =
        BusProxy.held("ledger", [
          v1["spec"],
          %{"publishes" => [%{"name" => @closed, "fields" => []}]}
        ])

      held_by_proxy(cluster, wide)

      v2 = publishing(generation(2, @new, %{"lastAvailable" => v1["spec"]}), names_of(2, "new"))
      run(:modify, v2)

      held = Enum.map(bus_config(cluster)["publishes"], & &1["name"])
      assert @closed in held
      assert @entry in held
    end

    test "keeps what it held and refuses a version that overflows it while another version runs",
         %{cluster: cluster} do
      v1 = publishing(generation(1, @old), [%{"name" => @entry, "fields" => ["amount"]}])
      run(:add, v1)
      rolled_out(cluster, "1", :complete)
      serving_pod(cluster, @old)

      # The pods run version 1, which lastAvailable does not name: it lags, at an earlier version.
      %{all: all} = BusProxy.max_rights()
      left = %{"publishes" => names_of(div(all, 243) - 10, "old")}
      {:ok, wide} = BusProxy.held("ledger", [v1["spec"], left])
      held_by_proxy(cluster, wide)
      before = bus_config(cluster)

      v2 =
        publishing(
          generation(2, @new, %{"lastAvailable" => %{}, "lastAvailableFrom" => "0"}),
          names_of(40, "new")
        )

      assert %{"status" => "False", "reason" => "EventsTooMany"} = ready(run(:modify, v2))
      assert Map.delete(bus_config(cluster), "nats") == Map.delete(before, "nats")
      assert @entry in Enum.map(bus_config(cluster)["publishes"], & &1["name"])
      # #2009: its user is kept to what it holds, which its configuration says.
      assert bus_user(cluster)["nats"]["pub"]["allow"] == Enum.sort(BusProxy.rights(wide))
    end

    # #2009: the user of the version in force would expire 30 days after its issue, so a refusal
    # that lasts must not stop it being issued again.
    test "keeps renewing the user of the version in force while a larger one is refused", %{
      cluster: cluster,
      account: account
    } do
      v1 = publishing(generation(1, @old), [%{"name" => @entry, "fields" => ["amount"]}])
      run(:add, v1)
      aged = aged_user(cluster, account, 21)
      before = Map.delete(bus_config(cluster), "nats")

      v2 = publishing(generation(2, @new, %{"lastAvailable" => v1["spec"]}), many_names())

      assert %{"status" => "False", "reason" => "EventsTooMany"} = ready(run(:modify, v2))
      renewed = bus_user(cluster)
      refute renewed["sub"] == aged
      assert renewed["nats"]["pub"] == %{"allow" => [@entry]}
      assert Map.delete(bus_config(cluster), "nats") == before
      assert image(cluster) == @old
      refute_received {:revoked, _users}

      bus_rolled_out(cluster)

      assert %{"status" => "False", "reason" => "EventsTooMany"} =
               ready(run(:reconcile, v2))

      assert_received {:revoked, [%{"user" => ^aged}]}
    end

    # #2009: a refusal can last, so the user renewed meanwhile holds the version in force's names,
    # not those of a version whose pods are gone.
    test "narrows to the version in force while a larger one is refused", %{cluster: cluster} do
      v1 = publishing(generation(1, @old), [%{"name" => @entry, "fields" => ["amount"]}])
      run(:add, v1)
      rolled_out(cluster, "1", :complete)
      serving_pod(cluster, @old)

      {:ok, wide} =
        BusProxy.held("ledger", [
          v1["spec"],
          %{"publishes" => [%{"name" => @closed, "fields" => []}]}
        ])

      held_by_proxy(cluster, wide)

      v2 =
        publishing(
          generation(2, @new, %{"lastAvailable" => v1["spec"], "lastAvailableFrom" => "1"}),
          many_names()
        )

      assert %{"status" => "False", "reason" => "EventsTooMany"} = ready(run(:modify, v2))
      assert bus_config(cluster)["publishes"] == [%{"name" => @entry, "fields" => ["amount"]}]
      assert bus_user(cluster)["nats"]["pub"] == %{"allow" => [@entry]}
    end

    # A version that completed before a pass saw it leaves lastAvailable behind, and a refusal keeps
    # it there: the proxy keeps what it holds, never the older version's names again.
    test "keeps what it holds, no wider, while a refusal finds lastAvailable lagging", %{
      cluster: cluster
    } do
      v1 = publishing(generation(1, @old), [%{"name" => @closed, "fields" => []}])
      run(:add, v1)

      v2 =
        publishing(generation(2, @new, %{"lastAvailable" => v1["spec"]}), [
          %{"name" => @entry, "fields" => []}
        ])

      run(:modify, v2)
      rolled_out(cluster, "2", :complete)
      serving_pod(cluster, @new)
      {:ok, narrow} = BusProxy.held("ledger", [v2["spec"]])
      held_by_proxy(cluster, narrow)

      v3 =
        publishing(
          generation(3, @new, %{"lastAvailable" => v1["spec"], "lastAvailableFrom" => "1"}),
          many_names()
        )

      assert %{"status" => "False", "reason" => "EventsTooMany"} = ready(run(:modify, v3))
      assert bus_config(cluster)["publishes"] == [%{"name" => @entry, "fields" => []}]
      assert bus_user(cluster)["nats"]["pub"] == %{"allow" => [@entry]}
    end

    # A version with no events, applied while version 1's pod still ran: the proxy kept version 1's
    # names until then.
    defp without_events_applied(cluster) do
      v1 = publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}])
      run(:add, v1)
      plain = generation(2, @new, %{"lastAvailable" => v1["spec"]})
      run(:modify, plain)
      assert bus(cluster, "Secret")
      rolled_out(cluster, "2", :complete)
      serving_pod(cluster, @new)

      publishing(
        generation(3, @new, %{"lastAvailable" => plain["spec"], "lastAvailableFrom" => "2"}),
        many_names()
      )
    end

    test "goes while a larger version is refused, once only a version with no events runs", %{
      cluster: cluster
    } do
      v3 = without_events_applied(cluster)
      user = bus_user(cluster)["sub"]

      assert %{"status" => "False", "reason" => "EventsTooMany", "message" => message} =
               ready(run(:modify, v3))

      refute message =~ "not renewed"
      refute bus(cluster, "Deployment")
      refute bus(cluster, "Secret")
      refute fetch(cluster, "NetworkPolicy", "ehos-env-production", "ehos-bus-ledger")
      assert_received {:revoked, [%{"user" => ^user}]}
    end

    test "stays while a larger version is refused and an old pod still terminates", %{
      cluster: cluster
    } do
      v3 = without_events_applied(cluster)

      put(cluster, %{
        "apiVersion" => "v1",
        "kind" => "Pod",
        "metadata" => %{
          "name" => "ledger-0",
          "namespace" => "ehos-env-production",
          "labels" => %{
            "ehos.empowered.house/application" => "ledger",
            "app.kubernetes.io/component" => "workload"
          },
          "deletionTimestamp" => "2026-11-30T10:00:00Z"
        },
        "status" => %{"phase" => "Running"}
      })

      assert %{"status" => "False", "reason" => "EventsTooMany"} = ready(run(:modify, v3))
      assert bus(cluster, "Secret")
      assert @entry in bus_user(cluster)["nats"]["pub"]["allow"]
    end

    # An operator before #2001 may have applied a version that is now refused: its pods run, so the
    # proxy keeps their names.
    test "keeps what it holds while the pods run the version now refused", %{cluster: cluster} do
      v1 = publishing(generation(1, @old), [%{"name" => @closed, "fields" => []}])
      run(:add, v1)

      v2 =
        publishing(
          generation(2, @new, %{"lastAvailable" => v1["spec"], "lastAvailableFrom" => "1"}),
          [%{"name" => @entry, "fields" => []}]
        )

      run(:modify, v2)
      rolled_out(cluster, "2", :complete)
      serving_pod(cluster, @new)

      assert %{"status" => "False", "reason" => "EventsTooMany"} =
               ready(run(:reconcile, publishing(v2, many_names())))

      assert @entry in Enum.map(bus_config(cluster)["publishes"], & &1["name"])
      assert @entry in bus_user(cluster)["nats"]["pub"]["allow"]
    end

    test "says in the refusal that the proxy is not kept while its environment's object is gone",
         %{cluster: cluster} do
      v1 = publishing(generation(1, @old), [%{"name" => @entry, "fields" => ["amount"]}])
      run(:add, v1)
      user = bus_user(cluster)["sub"]
      remove(cluster, "EhosEnvironment", "ehos-system", "production")

      v2 = publishing(generation(2, @new, %{"lastAvailable" => v1["spec"]}), many_names())

      assert %{"status" => "False", "reason" => "EventsTooMany", "message" => message} =
               ready(run(:modify, v2))

      assert message =~
               "The bus proxy of the version that runs now is not renewed: " <>
                 "The environment's EhosEnvironment is not found."

      assert bus_user(cluster)["sub"] == user
    end

    test "says in the refusal when the proxy of the version in force cannot be kept", %{
      cluster: cluster
    } do
      v1 = publishing(generation(1, @old), [%{"name" => @entry, "fields" => ["amount"]}])
      run(:add, v1)
      remove(cluster, "Secret", "ehos-system", "ehos-nats-keys")

      v2 = publishing(generation(2, @new, %{"lastAvailable" => v1["spec"]}), many_names())

      assert %{"status" => "False", "reason" => "EventsTooMany", "message" => message} =
               ready(run(:modify, v2))

      assert message =~ "one version may take"
      assert message =~ "The bus proxy of the version that runs now is not renewed:"
      assert message =~ "ehos-nats-keys"
    end

    test "refuses a union that overflows before it touches the data or ends a session", %{
      cluster: cluster
    } do
      v1 =
        deployment()
        |> put_in(["spec", "deployment"], "decision-1")
        |> publishing([%{"name" => @entry, "fields" => ["amount"]}])

      run(:add, v1)
      applied_by_cloudnativepg(cluster)
      run(:reconcile, v1)
      job_succeeded(cluster)
      granted = run(:reconcile, v1)
      rolled_out(cluster, "1", :complete)
      serving_pod(cluster, @old)

      # The pods run version 1, which lastAvailable does not name, and the proxy holds a wide union.
      %{all: all} = BusProxy.max_rights()
      left = %{"publishes" => names_of(div(all, 243) - 10, "old")}
      {:ok, wide} = BusProxy.held("ledger", [v1["spec"], left])
      held_by_proxy(cluster, wide)
      session_role(cluster, "ehos-s-cccccccccccccccccccc")
      flushed()

      v2 =
        v1
        |> put_in(["metadata", "generation"], 2)
        |> put_in(["spec", "image"], @new)
        |> put_in(["spec", "deployment"], "decision-2")
        |> publishing(names_of(40, "new"))
        |> Map.put(
          "status",
          Map.merge(status(granted), %{"lastAvailable" => %{}, "lastAvailableFrom" => "0"})
        )

      assert %{"status" => "False", "reason" => "EventsTooMany"} = ready(run(:modify, v2))
      assert for({:wrote, _how, {_kind, "ehos-data", _name}} <- flushed(), do: :written) == []

      assert fetch(cluster, "DatabaseRole", "ehos-data", "ehos-s-cccccccccccccccccccc")["spec"][
               "login"
             ]

      assert image(cluster) == @old
    end

    test "reads the workload's pods once on a pass that refuses a union", %{cluster: cluster} do
      v1 = publishing(generation(1, @old), [%{"name" => @entry, "fields" => ["amount"]}])
      run(:add, v1)
      rolled_out(cluster, "1", :complete)
      serving_pod(cluster, @old)

      %{all: all} = BusProxy.max_rights()
      left = %{"publishes" => names_of(div(all, 243) - 10, "old")}
      {:ok, wide} = BusProxy.held("ledger", [v1["spec"], left])
      held_by_proxy(cluster, wide)

      test = self()

      stub(KubeMock, :list, fn _conn, _api, kind, namespace, labels ->
        send(test, {:listed, kind, namespace})
        {:ok, listed(cluster, kind, namespace, labels)}
      end)

      mock_get_recording(cluster, test)

      v2 =
        publishing(
          generation(2, @new, %{"lastAvailable" => v1["spec"], "lastAvailableFrom" => "0"}),
          names_of(40, "new")
        )

      assert %{"status" => "False", "reason" => "EventsTooMany", "message" => message} =
               ready(run(:modify, v2))

      # The union's refusal, not one version's: version 2 alone fits, and the proxy is kept.
      refute message =~ "one version may take"
      assert @entry in Enum.map(bus_config(cluster)["publishes"], & &1["name"])

      reads = flushed()
      assert for({:listed, "Pod", "ehos-env-production"} <- reads, do: :pods) == [:pods]

      # One read before anything is applied (`Rollout.next/2`), and one for the bus proxy's plan.
      assert for({:read, "Deployment", "ehos-env-production", "ledger"} <- reads, do: :read) ==
               [:read, :read]
    end

    test "is checked only where a proxy is made: without events a large version is applied", %{
      cluster: cluster
    } do
      stub(SettingsMock, :nats, fn -> nil end)
      stub(SettingsMock, :environment, &settings/0)

      result = run(:add, publishing(generation(1, @old), many_names()))

      assert %{"status" => "False", "reason" => "EventsNotInstalled"} = ready(result)
      assert fetch(cluster, "Deployment", "ehos-env-production", "ledger")
    end

    test "is refused for a name not the application's own", %{cluster: cluster} do
      result =
        run(:add, publishing(generation(1, @old), [%{"name" => "billing.x.v1", "fields" => []}]))

      assert %{"status" => "False", "reason" => "BusProxyNotApplied"} = ready(result)
      refute bus(cluster, "Deployment")
    end

    test "is not made where the installation runs no events, and Ready says so", %{
      cluster: cluster
    } do
      stub(SettingsMock, :nats, fn -> nil end)
      stub(SettingsMock, :environment, &settings/0)

      # The operator has no Role in ehos-bus there: nothing is read or written in it.
      test = self()

      stub(KubeMock, :list, fn
        _conn, _api, _kind, "ehos-bus", _labels ->
          send(test, :touched_bus)
          {:error, :forbidden}

        _conn, _api, kind, namespace, labels ->
          {:ok, listed(cluster, kind, namespace, labels)}
      end)

      stub(KubeMock, :get, fn
        _conn, _api, _kind, "ehos-bus", _name ->
          send(test, :touched_bus)
          {:error, :forbidden}

        _conn, _api, kind, namespace, name ->
          found(fetch(cluster, kind, namespace, name))
      end)

      result = run(:add, publishing(generation(1, @old), [%{"name" => @entry, "fields" => []}]))
      refute_received :touched_bus

      assert %{"status" => "False", "reason" => "EventsNotInstalled"} = ready(result)
      assert fetch(cluster, "Deployment", "ehos-env-production", "ledger")
      refute Map.has_key?(workload_env(cluster), "EHOS_BUS_URL")
      refute bus(cluster, "Deployment")
    end

    test "touches nothing in ehos-bus for a deployment that never used events, where none run", %{
      cluster: cluster
    } do
      stub(SettingsMock, :nats, fn -> nil end)
      stub(SettingsMock, :environment, &settings/0)
      test = self()

      stub(KubeMock, :list, fn
        _conn, _api, _kind, "ehos-bus", _labels ->
          send(test, :touched_bus)
          {:error, :forbidden}

        _conn, _api, kind, namespace, labels ->
          {:ok, listed(cluster, kind, namespace, labels)}
      end)

      stub(KubeMock, :get, fn
        _conn, _api, _kind, "ehos-bus", _name ->
          send(test, :touched_bus)
          {:error, :forbidden}

        _conn, _api, kind, namespace, name ->
          found(fetch(cluster, kind, namespace, name))
      end)

      assert %{"status" => "True"} = ready(run(:add, generation(1, @old)))
      run(:modify, deployment(deleting: true, data: false))

      refute_received :touched_bus
    end

    test "is never made for a deployment that neither publishes nor subscribes", %{
      cluster: cluster
    } do
      run(:add, generation(1, @old))

      refute bus(cluster, "Deployment")
      refute Map.has_key?(workload_env(cluster), "EHOS_BUS_URL")
    end
  end

  defp flushed do
    receive do
      message -> [message | flushed()]
    after
      0 -> []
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

      # The API server keeps stringData as data, replacing what data held under the same key.
      Agent.update(
        cluster,
        &Map.update(&1, key(manifest), stored(manifest), fn old ->
          deep_merge(old, string_data(manifest))
        end)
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

  # The chart lists `name` as a database outside the installation (D-170).
  defp mock_settings_listing(name, gone \\ false) do
    external = %{
      name => %{
        version: 17,
        host: "billing-db.example.com",
        port: 5432,
        database: "apps",
        address_ranges: ["10.20.0.0/24"],
        managing_role_secret: "billing-managing-role",
        administrator_role: nil,
        gone: gone,
        channel_binding: :require
      }
    }

    stub(SettingsMock, :environment, fn ->
      %{settings() | external_resources: external}
    end)
  end

  # Listing anything in ehos-data is forbidden, as for an operator with no Role there.
  defp mock_list_refused_in_data(cluster) do
    stub(KubeMock, :list, fn
      _conn, _api, _kind, "ehos-data", _labels ->
        {:error, :forbidden}

      _conn, _api, kind, namespace, labels ->
        {:ok, listed(cluster, kind, namespace, labels)}
    end)
  end

  # As mock_get/1, and each read is sent to `test`.
  defp mock_get_recording(cluster, test) do
    stub(KubeMock, :get, fn _conn, _api, kind, namespace, name ->
      send(test, {:read, kind, namespace, name})
      found(fetch(cluster, kind, namespace, name))
    end)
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

  # Every list but that of the sessions' roles, which a removal reads first (D-171) and finds none.
  defp mock_every_list(answer) do
    stub(KubeMock, :list, fn
      _conn, _api, "DatabaseRole", "ehos-data", _labels -> {:ok, []}
      _conn, _api, _kind, _ns, _labels -> answer
    end)
  end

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
