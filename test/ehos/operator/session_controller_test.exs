defmodule Ehos.Operator.SessionControllerTest do
  # D-171: the operator makes a session's role from its EhosSession, on the instance its
  # deployment's binding names, and ends and drops it at the session's end, when the object is
  # deleted, when its deployment goes and when its Secret is replaced.
  #
  # The API is a small in-memory cluster behind Ehos.Operator.KubeMock: each test says what it
  # holds, plays CloudNativePG's part where it matters, and reads back what the operator wrote.
  use ExUnit.Case, async: true
  use Bonny.Axn.Test

  import Hammox

  alias Ehos.Operator.{KubeMock, SessionController, SessionRoleController}

  @moduletag evidence: "D-171"
  @moduletag :capture_log

  @name "ehos-s-k3v9q0w2m7d1x8c4b6na"
  @role "ehos_s_k3v9q0w2m7d1x8c4b6na"
  @secret "ehos-role-ehos-s-k3v9q0w2m7d1x8c4b6na"
  @forbidden ~s(secrets "#{@secret}" is forbidden: User "system:serviceaccount:ehos-data:shared" ) <>
               ~s(cannot get resource "secrets" in API group "" in the namespace "ehos-data")

  setup :verify_on_exit!
  setup {Ehos.SettingsStubs, :real}

  setup do
    {:ok, cluster} = Agent.start_link(fn -> %{} end)
    mock_cluster(cluster, self())
    put(cluster, deployment())
    %{cluster: cluster}
  end

  defp verifier do
    key = fn -> Base.encode64(:crypto.strong_rand_bytes(32)) end
    "SCRAM-SHA-256$4096:#{Base.encode64(:crypto.strong_rand_bytes(16))}$#{key.()}:#{key.()}"
  end

  defp from_now(seconds),
    do:
      DateTime.utc_now()
      |> DateTime.add(seconds)
      |> DateTime.truncate(:second)
      |> DateTime.to_iso8601()

  defp session(opts \\ []) do
    metadata =
      %{
        "name" => @name,
        "namespace" => "ehos-system",
        "generation" => 1,
        "resourceVersion" => "1",
        "creationTimestamp" => from_now(-60),
        "finalizers" => Keyword.get(opts, :finalizers, [SessionController.finalizer()])
      }
      |> then(&if(opts[:deleting], do: Map.put(&1, "deletionTimestamp", from_now(0)), else: &1))

    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosSession",
      "metadata" => metadata,
      "spec" => %{
        "application" => "ledger",
        "environment" => "production",
        "level" => Keyword.get(opts, :level, "read"),
        "role" => @role,
        "verifier" => Keyword.get(opts, :verifier, verifier()),
        "publicKey" => "AAAA",
        "end" => Keyword.get(opts, :end, from_now(3600))
      },
      "status" => Keyword.get(opts, :status, %{})
    }
  end

  defp deployment(opts \\ []) do
    metadata = %{"name" => "ledger-production", "namespace" => "ehos-system"}

    metadata =
      if opts[:deleting], do: Map.put(metadata, "deletionTimestamp", from_now(0)), else: metadata

    data = %{"resource" => "shared", "schema" => "ehos_ledger_production"}
    data = if opts[:location], do: Map.put(data, "location", opts[:location]), else: data
    spec = %{"application" => "ledger", "environment" => "production", "data" => data}

    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => metadata,
      "spec" => spec,
      # Available, unless the test says it rolls out (D-149).
      "status" => if(opts[:rolling_out], do: %{}, else: %{"lastAvailable" => spec})
    }
  end

  defp run(action, resource) do
    action
    |> axn(resource: resource, conn: %K8s.Conn{})
    |> SessionController.call(SessionController.init([]))
  end

  # A pass, then the next from the status it wrote, as the API server would hold it.
  defp passes(session, count) do
    Enum.reduce(1..count, {session, nil}, fn _pass, {session, _axn} ->
      axn = run(:reconcile, session)
      # A pass that writes nothing leaves the status as it was.
      {Map.put(session, "status", axn.status || session["status"]), axn}
    end)
  end

  defp condition(axn_or_status, type) do
    status = if is_struct(axn_or_status), do: axn_or_status.status, else: axn_or_status
    Enum.find(status["conditions"] || [], &(&1["type"] == type))
  end

  defp role(cluster), do: fetch(cluster, "DatabaseRole", @name)

  # What the pass wrote, in order: the cluster's writes and the status it recorded mid-pass.
  defp writes do
    receive do
      {:wrote, _verb, _key} = write -> [write | writes()]
      {:status, status} -> [{:recorded, status["writtenSecretResourceVersion"]} | writes()]
    after
      0 -> []
    end
  end

  defp flush_writes do
    receive do
      {:wrote, _verb, _key} -> flush_writes()
      {:status, _status} -> flush_writes()
    after
      0 -> :ok
    end
  end


  defp secret(cluster), do: fetch(cluster, "Secret", @secret)

  # What CloudNativePG reports once it has applied the role's object as it is now, with the
  # version of the Secret it read: the one there, unless the test says another.
  defp applied(cluster, version \\ nil) do
    version = version || secret(cluster)["metadata"]["resourceVersion"]

    update(cluster, "DatabaseRole", @name, fn role ->
      Map.put(role, "status", %{
        "applied" => true,
        "observedGeneration" => role["metadata"]["generation"],
        "secretResourceVersion" => version
      })
    end)
  end

  # D-170: EHOS opens no data session on a database outside the installation, whatever the
  # governance plane wrote.
  describe "a session whose binding is on a database outside the installation" do
    @describetag evidence: "D-170"

    setup do
      outside = %{
        "shared" => %{
          version: 17,
          host: "billing-db.example.com",
          port: 5432,
          database: "apps",
          address_ranges: ["10.20.0.0/24"],
          managing_role_secret: "billing-managing-role",
          administrator_role: nil,
          gone: false
        }
      }

      stub(Ehos.Operator.SettingsMock, :environment, fn ->
        %{Ehos.OperatorSettings.environment() | external_resources: outside}
      end)

      # As for an operator with no Role in ehos-data: nothing there is read for it.
      stub(KubeMock, :get, fn
        _conn, _api, kind, "ehos-data", _name -> flunk("read #{kind} in ehos-data")
        _conn, _api, "EhosDeployment", _namespace, _name -> {:ok, deployment()}
      end)

      :ok
    end

    test "gets no Secret and no role, and is ended at once" do
      # The second pass finds it ended, and keeps it so.
      {session, _axn} = passes(session(), 2)
      status = session["status"]

      refute_received {:wrote, _verb, _key}
      assert %{"status" => "True", "reason" => "OutsideInstallation"} = condition(status, "Ended")
      assert %{"status" => "True"} = condition(status, "RoleDropped")
      assert %{"status" => "False"} = condition(status, "RoleApplied")
    end

    # Every other refusal ends the role in ehos-data, where an operator with no instance listed
    # has no right to look.
    test "past its end, is ended as outside without reading ehos-data" do
      {session, _axn} = passes(session(end: from_now(-10)), 1)

      assert %{"status" => "True", "reason" => "OutsideInstallation"} =
               condition(session["status"], "Ended")
    end

    test "deleted before any pass, lets its object go" do
      run(:modify, session(deleting: true))

      assert_received {:finalizers, []}
    end

    # The resource was an instance's when the role was made: it is ended and dropped there.
    test "whose role was applied before, is ended as any other" do
      stub(KubeMock, :get, fn
        _conn, _api, "EhosDeployment", _namespace, _name -> {:ok, deployment()}
        _conn, _api, _kind, _namespace, _name -> {:error, :not_found}
      end)

      status = %{
        "conditions" => [%{"type" => "RoleApplied", "status" => "True", "reason" => "Applied"}]
      }

      {session, _axn} = passes(session(status: status), 1)

      assert %{"reason" => "OutsideInstallation"} = condition(session["status"], "Ended")
      assert_received {:wrote, :delete, {"Secret", @secret}}
    end

    # The first read of its deployment fails, the second succeeds: the binding it reads is still
    # outside, and no role is made for it.
    test "makes no role when the first read of its deployment failed" do
      {:ok, reads} = Agent.start_link(fn -> 0 end)

      stub(KubeMock, :get, fn
        _conn, _api, kind, "ehos-data", _name ->
          flunk("read #{kind} in ehos-data")

        _conn, _api, "EhosDeployment", _namespace, _name ->
          if Agent.get_and_update(reads, &{&1, &1 + 1}) == 0,
            do: {:error, :timeout},
            else: {:ok, deployment()}
      end)

      {session, _axn} = passes(session(), 1)

      refute_received {:wrote, _verb, _key}

      assert %{"status" => "True", "reason" => "OutsideInstallation"} =
               condition(session["status"], "Ended")
    end

    # Its role, applied on an instance before, has not been ended yet: the finalizer holds.
    test "deleted while its role made before is still ending, keeps its finalizer" do
      stub(KubeMock, :get, fn
        _conn, _api, "DatabaseRole", _namespace, _name -> {:error, :timeout}
        _conn, _api, "EhosDeployment", _namespace, _name -> {:ok, deployment()}
      end)

      status = %{
        "conditions" => [
          %{"type" => "RoleApplied", "status" => "False", "reason" => "Ending"},
          %{"type" => "Ended", "status" => "False", "reason" => "OutsideInstallation"},
          %{"type" => "RoleDropped", "status" => "False", "reason" => "Ending"}
        ],
        "secretResourceVersion" => "100"
      }

      run(:modify, session(deleting: true, status: status))

      refute_received {:finalizers, _finalizers}
    end

    test "lets its object go when it is deleted, with nothing to end" do
      {session, _axn} = passes(session(), 1)

      run(:modify, put_in(session, ["metadata", "deletionTimestamp"], from_now(0)))

      assert_received {:finalizers, []}
    end
  end

  describe "a new session" do
    test "gets its Secret, then its role, a member of its level's group, and waits for it", %{
      cluster: cluster
    } do
      session = session(level: "write")

      axn = run(:add, session)

      assert_received {:wrote, :create, {"Secret", @secret}}
      assert_received {:wrote, :create, {"DatabaseRole", @name}}

      assert secret(cluster)["stringData"]["password"] == session["spec"]["verifier"]
      assert role(cluster)["spec"]["inRoles"] == ["ehos_ledger_production_write"]
      assert role(cluster)["spec"]["validUntil"] == session["spec"]["end"]
      assert role(cluster)["spec"]["cluster"] == %{"name" => "shared"}

      assert %{"status" => "False", "reason" => "Waiting"} = condition(axn, "RoleApplied")
    end

    test "says the role is applied once CloudNativePG has applied it, and keeps its Secret's version",
         %{cluster: cluster} do
      {session, _axn} = passes(session(), 1)
      applied(cluster)

      axn = run(:reconcile, session)

      assert %{"status" => "True", "reason" => "Applied"} = condition(axn, "RoleApplied")
      assert axn.status["secretResourceVersion"] == secret(cluster)["metadata"]["resourceVersion"]
      assert condition(axn, "Ended") == nil
    end

    test "gets the finalizer the first time the operator sees it", %{cluster: _cluster} do
      run(:add, session(finalizers: []))

      assert_received {:finalizers, [finalizer]}
      assert finalizer == SessionController.finalizer()
    end

    test "on a deployment without a database is ended, and nothing is written", %{
      cluster: cluster
    } do
      put(cluster, Map.update!(deployment(), "spec", &Map.delete(&1, "data")))

      axn = run(:add, session())

      refute_received {:wrote, :create, _key}
      assert %{"status" => "True", "reason" => "NoDatabase"} = condition(axn, "Ended")
      assert %{"status" => "True"} = condition(axn, "RoleDropped")
    end

    # D-196: the binding was made outside the installation, and the settings now give an instance
    # of its name: no role is made there.
    test "on a binding made elsewhere than the settings give, is ended, and nothing is written",
         %{
           cluster: cluster
         } do
      place = %{
        "provider" => "external",
        "host" => "billing-db.example.com",
        "port" => 5432,
        "database" => "apps"
      }

      put(cluster, deployment(location: place))
      axn = run(:add, session())

      refute_received {:wrote, :create, _key}
      assert %{"status" => "True", "reason" => "ResourceMoved"} = condition(axn, "Ended")
    end

    @tag evidence: "D-149"
    test "while its deployment rolls out a spec not yet available, is ended, and nothing is written",
         %{cluster: cluster} do
      put(cluster, deployment(rolling_out: true))
      axn = run(:add, session())

      refute_received {:wrote, :create, _key}
      assert %{"status" => "True", "reason" => "DeploymentRollingOut"} = condition(axn, "Ended")
    end

    test "with no deployment, or one being removed, is ended, and nothing is written", %{
      cluster: cluster
    } do
      put(cluster, deployment(deleting: true))
      axn = run(:add, session())
      assert %{"status" => "True", "reason" => "DeploymentRemoved"} = condition(axn, "Ended")

      Agent.update(cluster, &Map.delete(&1, {"EhosDeployment", "ledger-production"}))
      axn = run(:add, session())
      assert %{"status" => "True", "reason" => "NoDeployment"} = condition(axn, "Ended")

      refute_received {:wrote, :create, _key}
    end

    test "naming a deployment of another application by its name is ended, and nothing is written",
         %{cluster: cluster} do
      # A deployment named ledger-production whose spec is another application's.
      put(
        cluster,
        deployment()
        |> put_in(["spec", "application"], "ledger-x")
        |> put_in(["spec", "environment"], "production")
        |> put_in(["spec", "data", "schema"], "ehos_ledger_x_production")
      )

      axn = run(:add, session())

      refute_received {:wrote, :create, _key}
      assert %{"status" => "True", "reason" => "NoDeployment"} = condition(axn, "Ended")
    end

    test "whose end lies past the installation's ceiling from its creation is never made", %{
      cluster: _cluster
    } do
      axn = run(:add, session(end: from_now(8 * 3600 + 60)))

      refute_received {:wrote, :create, _key}
      assert %{"status" => "True", "reason" => "PastCeiling"} = condition(axn, "Ended")
    end

    # A session the operator cannot read ends, rather than stop every other reconcile.
    test "that the operator cannot read is ended, and nothing is written", %{cluster: _cluster} do
      axn = run(:add, put_in(session(), ["spec", "level"], "admin"))

      refute_received {:wrote, :create, _key}
      assert %{"status" => "True", "reason" => "NotValid"} = condition(axn, "Ended")
    end

    test "whose end has a lower-case t and z, which the API server takes, is made", %{
      cluster: cluster
    } do
      ends = String.downcase(from_now(3600))
      run(:add, session(end: ends))

      assert role(cluster)["spec"]["validUntil"] == String.upcase(ends)
    end
  end

  describe "a session's Secret" do
    # D-171, #1594: its version is in the session's status before its role's object is written.
    test "has its version recorded before the role's object is written", %{cluster: cluster} do
      axn = run(:add, session())
      version = secret(cluster)["metadata"]["resourceVersion"]

      assert writes() == [
               {:wrote, :create, {"Secret", @secret}},
               {:recorded, version},
               {:wrote, :create, {"DatabaseRole", @name}}
             ]

      assert axn.status["writtenSecretResourceVersion"] == version
    end

    test "replaced before CloudNativePG first applies the role ends the session", %{
      cluster: cluster
    } do
      {session, _axn} = passes(session(), 1)
      applied(cluster, "replaced")

      axn = run(:reconcile, session)

      assert %{"status" => "False", "reason" => "SecretReplaced"} = condition(axn, "Ended")
      assert role(cluster)["spec"]["login"] == false
      assert axn.status["secretResourceVersion"] == nil
    end

    test "whose version cannot be recorded gets no role, and is written again", %{
      cluster: cluster
    } do
      expect(KubeMock, :apply_status, fn _conn, _object -> {:error, :timeout} end)

      axn = run(:add, session())

      refute_received {:wrote, :create, {"DatabaseRole", @name}}
      assert %{"status" => "False", "reason" => "NotApplied"} = condition(axn, "RoleApplied")
      assert axn.status["writtenSecretResourceVersion"] == nil

      first = secret(cluster)["metadata"]["resourceVersion"]
      stub(KubeMock, :apply_status, fn _conn, _object -> :ok end)
      run(:reconcile, Map.put(session(), "status", axn.status))

      assert_received {:wrote, :delete, {"Secret", @secret}}
      assert role(cluster)
      refute secret(cluster)["metadata"]["resourceVersion"] == first
    end
  end

  describe "a session's Secret, against what was recorded" do
    test "applied with no version reported, where one was written, ends the session", %{
      cluster: cluster
    } do
      {session, _axn} = passes(session(), 1)

      update(cluster, "DatabaseRole", @name, fn role ->
        Map.put(role, "status", %{"applied" => true, "observedGeneration" => 1})
      end)

      axn = run(:reconcile, session)

      assert %{"status" => "False", "reason" => "SecretReplaced"} = condition(axn, "Ended")
    end

    # Deleted by someone before CloudNativePG applied it: made again, naming the Secret whose
    # version was recorded, which CloudNativePG's first application is then compared with.
    test "whose role was deleted before it was applied has its role made again", %{
      cluster: cluster
    } do
      {session, _axn} = passes(session(), 1)
      Agent.update(cluster, &Map.delete(&1, {"DatabaseRole", @name}))
      flush_writes()

      run(:reconcile, session)

      assert writes() == [{:wrote, :create, {"DatabaseRole", @name}}]
      applied(cluster)
      axn = run(:reconcile, session)
      assert %{"status" => "True", "reason" => "Applied"} = condition(axn, "RoleApplied")
    end

    test "of a session written before the version was recorded is taken as CloudNativePG applies it",
         %{cluster: cluster} do
      {session, _axn} = passes(session(), 1)
      session = update_in(session["status"], &Map.delete(&1, "writtenSecretResourceVersion"))
      applied(cluster, "any")

      axn = run(:reconcile, session)

      assert %{"status" => "True", "reason" => "Applied"} = condition(axn, "RoleApplied")
      assert axn.status["secretResourceVersion"] == "any"
    end
  end

  describe "an earlier end" do
    # D-171, #1595: an end moved earlier but still ahead reaches the role while it lives.
    test "moves the role's validUntil, and the role still signs in until it", %{cluster: cluster} do
      {session, _axn} = passes(session(), 1)
      applied(cluster)
      {session, _axn} = passes(session, 1)
      earlier = from_now(600)
      flush_writes()

      axn = run(:reconcile, put_in(session, ["spec", "end"], earlier))

      assert_received {:wrote, :merge, {"DatabaseRole", @name}}
      assert role(cluster)["spec"]["validUntil"] == earlier
      assert role(cluster)["spec"]["login"] == true
      assert %{"status" => "True", "reason" => "Applied"} = condition(axn, "RoleApplied")

      # Until CloudNativePG applies it, the role is still said to sign in, and nothing is written.
      flush_writes()
      session = Map.put(put_in(session, ["spec", "end"], earlier), "status", axn.status)
      axn = run(:reconcile, session)
      refute_received {:wrote, _verb, _key}
      assert %{"status" => "True"} = condition(axn, "RoleApplied")

      applied(cluster)
      axn = run(:reconcile, Map.put(session, "status", axn.status))
      refute_received {:wrote, _verb, _key}
      assert %{"status" => "True", "reason" => "Applied"} = condition(axn, "RoleApplied")
      assert condition(axn, "Ended") == nil
    end

    test "that cannot be written yet leaves the role said to sign in, and is tried again", %{
      cluster: cluster
    } do
      {session, _axn} = passes(session(), 1)
      applied(cluster)
      {session, _axn} = passes(session, 1)
      earlier = put_in(session, ["spec", "end"], from_now(600))
      expect(KubeMock, :merge, fn _conn, _object, _changes -> {:error, :conflict} end)

      axn = run(:reconcile, earlier)

      assert %{"status" => "True", "message" => message} = condition(axn, "RoleApplied")
      assert message =~ "failed"

      mock_cluster(cluster, self())
      run(:reconcile, Map.put(earlier, "status", axn.status))
      assert role(cluster)["spec"]["validUntil"] == earlier["spec"]["end"]
    end
  end

  describe "the touch" do
    # D-171, #1538: the instance read the role before it could read the Secret, and would wait
    # CloudNativePG's 30-second interval.
    test "has CloudNativePG reconcile a role whose Secret it could not read, at most 3 times", %{
      cluster: cluster
    } do
      {session, _axn} = passes(session(), 1)

      for count <- 1..4 do
        update(
          cluster,
          "DatabaseRole",
          @name,
          &Map.put(&1, "status", %{"applied" => false, "message" => @forbidden})
        )

        run(:reconcile, session)

        touched = role(cluster)["metadata"]["annotations"]["ehos.empowered.house/touched"]
        assert touched == "#{min(count, 3)}"
      end
    end
  end

  describe "an end" do
    test "at the session's end takes the role's sign-in and group, then deletes it and its Secret",
         %{cluster: cluster} do
      {session, _axn} = passes(session(), 1)
      applied(cluster)
      {session, _axn} = passes(session, 1)

      ended = put_in(session, ["spec", "end"], from_now(-1))
      axn = run(:reconcile, ended)

      assert role(cluster)["spec"]["login"] == false
      assert role(cluster)["spec"]["inRoles"] == []
      assert %{"status" => "False", "reason" => "Expired"} = condition(axn, "Ended")

      applied(cluster)
      axn = run(:reconcile, Map.put(ended, "status", axn.status))

      assert_received {:wrote, :delete, {"DatabaseRole", @name}}
      assert_received {:wrote, :delete, {"Secret", @secret}}
      assert %{"status" => "True", "reason" => "Expired"} = condition(axn, "Ended")
      assert %{"status" => "False", "reason" => "Ended"} = condition(axn, "RoleApplied")

      axn = run(:reconcile, Map.put(ended, "status", axn.status))
      assert %{"status" => "True", "reason" => "Dropped"} = condition(axn, "RoleDropped")
    end

    test "deletes neither the role nor its Secret before CloudNativePG has applied it", %{
      cluster: cluster
    } do
      put(cluster, %{
        "apiVersion" => "postgresql.cnpg.io/v1",
        "kind" => "DatabaseRole",
        "metadata" => %{"name" => @name, "namespace" => "ehos-data"},
        "spec" => %{
          "login" => true,
          "inRoles" => ["ehos_ledger_production_read"],
          "validUntil" => from_now(60)
        }
      })

      passes(session(end: from_now(-1)), 3)

      refute_received {:wrote, :delete, _key}
      assert role(cluster)["spec"]["login"] == false
    end

    test "of a session whose Secret was replaced ends it, and says why", %{cluster: cluster} do
      {session, _axn} = passes(session(), 1)
      applied(cluster)
      {session, _axn} = passes(session, 1)
      applied(cluster, "another")

      axn = run(:reconcile, session)

      assert %{"status" => "False", "reason" => "SecretReplaced"} = condition(axn, "Ended")
      assert role(cluster)["spec"]["login"] == false
    end

    test "is for good: an ended session's role is never made to sign in again", %{
      cluster: cluster
    } do
      {session, _axn} = passes(session(end: from_now(-1)), 3)
      assert condition(session["status"], "Ended")

      later = put_in(session, ["spec", "end"], from_now(3600))
      passes(later, 2)

      assert role(cluster) == nil
      refute_received {:wrote, :create, _key}
    end
  end

  describe "a session's role deleted by someone" do
    test "after it was applied is never made again, and the session ends", %{cluster: cluster} do
      {session, _axn} = passes(session(), 1)
      applied(cluster)
      {session, _axn} = passes(session, 1)
      Agent.update(cluster, &Map.delete(&1, {"DatabaseRole", @name}))
      flush_writes()

      axn = run(:reconcile, session)

      refute_received {:wrote, :create, {"DatabaseRole", @name}}
      assert %{"status" => "True"} = condition(axn, "RoleDropped")
      assert %{"reason" => "RoleDeleted"} = condition(axn, "Ended")
    end

    # A session written before the operator recorded the Secret's version.
    test "applied with no Secret version reported is not made again either", %{cluster: cluster} do
      {session, _axn} = passes(session(), 1)
      session = update_in(session["status"], &Map.delete(&1, "writtenSecretResourceVersion"))

      update(cluster, "DatabaseRole", @name, fn role ->
        Map.put(role, "status", %{"applied" => true, "observedGeneration" => 1})
      end)

      {session, _axn} = passes(session, 1)
      assert session["status"]["secretResourceVersion"] == nil
      Agent.update(cluster, &Map.delete(&1, {"DatabaseRole", @name}))
      flush_writes()

      axn = run(:reconcile, session)

      refute_received {:wrote, :create, {"DatabaseRole", @name}}
      assert %{"reason" => "RoleDeleted"} = condition(axn, "Ended")
    end
  end

  describe "an ended session" do
    test "whose role is dropped asks the cluster nothing more", %{cluster: _cluster} do
      {session, _axn} = passes(session(end: from_now(-1)), 2)
      assert %{"status" => "True"} = condition(session["status"], "RoleDropped")
      flush_writes()

      run(:reconcile, session)

      refute_received {:wrote, _verb, _key}
    end
  end

  describe "a deleted session" do
    test "keeps its finalizer until its role is ended and its object deleted", %{cluster: cluster} do
      {session, _axn} = passes(session(), 1)
      applied(cluster)

      deleting = put_in(session, ["metadata", "deletionTimestamp"], from_now(0))
      run(:modify, deleting)

      refute_received {:finalizers, _list}
      assert role(cluster)["spec"]["login"] == false

      applied(cluster)
      run(:modify, deleting)

      assert_received {:wrote, :delete, {"DatabaseRole", @name}}
      assert_received {:finalizers, []}
    end
  end

  describe "a session's role" do
    test "whose session is gone is ended and dropped", %{cluster: cluster} do
      {session, _axn} = passes(session(), 1)
      applied(cluster)
      Agent.update(cluster, &Map.delete(&1, {"EhosSession", @name}))
      _ = session

      orphan = role(cluster)

      :reconcile
      |> axn(resource: orphan, conn: %K8s.Conn{})
      |> SessionRoleController.call(SessionRoleController.init([]))

      assert role(cluster)["spec"]["login"] == false

      applied(cluster)

      :reconcile
      |> axn(resource: role(cluster), conn: %K8s.Conn{})
      |> SessionRoleController.call(SessionRoleController.init([]))

      assert role(cluster) == nil
      assert secret(cluster) == nil
    end

    test "whose session is there reconciles the session", %{cluster: cluster} do
      {session, _axn} = passes(session(), 1)
      put(cluster, session)

      :modify
      |> axn(resource: role(cluster), conn: %K8s.Conn{}, operator: Ehos.RecordingOperator)
      |> SessionRoleController.call(SessionRoleController.init([]))

      assert_received {:passed, :reconcile, @name}
    end

    test "at the periodic list, whose session is there, leaves it to the session's own pass", %{
      cluster: cluster
    } do
      {session, _axn} = passes(session(), 1)
      put(cluster, session)

      :reconcile
      |> axn(resource: role(cluster), conn: %K8s.Conn{}, operator: Ehos.RecordingOperator)
      |> SessionRoleController.call(SessionRoleController.init([]))

      refute_received {:passed, :reconcile, @name}
    end

    test "found after its session says its role is dropped is ended", %{cluster: cluster} do
      {session, _axn} = passes(session(end: from_now(-1)), 2)
      assert %{"status" => "True"} = condition(session["status"], "RoleDropped")
      put(cluster, session)

      # A pass that read the session before it ended made the role after it was dropped.
      put(cluster, %{
        "apiVersion" => "postgresql.cnpg.io/v1",
        "kind" => "DatabaseRole",
        "metadata" => %{
          "name" => @name,
          "namespace" => "ehos-data",
          "labels" => %{"ehos.empowered.house/session" => @name}
        },
        "spec" => %{
          "login" => true,
          "inRoles" => ["ehos_ledger_production_read"],
          "validUntil" => from_now(600)
        }
      })

      :add
      |> axn(resource: role(cluster), conn: %K8s.Conn{}, operator: Ehos.RecordingOperator)
      |> SessionRoleController.call(SessionRoleController.init([]))

      assert role(cluster)["spec"]["login"] == false
      assert role(cluster)["spec"]["inRoles"] == []
    end

    test "is watched in ehos-data by its session label" do
      query = SessionRoleController.query()
      selector = query.query_params[:labelSelector]

      assert query.path_params[:namespace] == "ehos-data"
      assert selector.match_labels == %{"app.kubernetes.io/managed-by" => {"=", "ehos-operator"}}

      assert [%{"key" => "ehos.empowered.house/session", "operator" => "Exists"}] =
               selector.match_expressions
    end
  end

  defp key(%{"kind" => kind, "metadata" => %{"name" => name}}), do: {kind, name}

  defp put(cluster, manifest),
    do: Agent.update(cluster, &Map.put(&1, key(manifest), stored(manifest)))

  # Each write gets a version of its own, as the API server gives one.
  defp stored(manifest) do
    manifest
    |> put_in(
      [Access.key("metadata", %{}), "resourceVersion"],
      Integer.to_string(System.unique_integer([:positive]))
    )
    |> update_in(["metadata"], &Map.put_new(&1, "generation", 1))
  end

  defp fetch(cluster, kind, name), do: Agent.get(cluster, &Map.get(&1, {kind, name}))

  defp update(cluster, kind, name, fun),
    do: Agent.update(cluster, &Map.update!(&1, {kind, name}, fun))

  defp deep_merge(left, right) when is_map(left) and is_map(right),
    do: Map.merge(left, right, fn _key, l, r -> deep_merge(l, r) end)

  defp deep_merge(_left, right), do: right

  # A change to the spec moves the generation, as the API server does.
  defp merged(object, changes) do
    generation = object["metadata"]["generation"] || 1
    bump = if Map.has_key?(changes, "spec"), do: 1, else: 0

    object
    |> deep_merge(changes)
    |> put_in(["metadata", "generation"], generation + bump)
  end

  defp created(state, manifest) do
    if Map.has_key?(state, key(manifest)),
      do: {{:error, :already_exists}, state},
      else: {:ok, Map.put(state, key(manifest), stored(manifest))}
  end

  defp mock_cluster(cluster, test) do
    stub(KubeMock, :get, fn _conn, _api, kind, _namespace, name ->
      case fetch(cluster, kind, name) do
        nil -> {:error, :not_found}
        object -> {:ok, object}
      end
    end)

    stub(KubeMock, :create, fn _conn, manifest ->
      send(test, {:wrote, :create, key(manifest)})

      Agent.get_and_update(cluster, &created(&1, manifest))
    end)

    stub(KubeMock, :create_returning, fn _conn, manifest ->
      send(test, {:wrote, :create, key(manifest)})

      case Agent.get_and_update(cluster, &created(&1, manifest)) do
        :ok -> {:ok, fetch(cluster, manifest["kind"], manifest["metadata"]["name"])}
        refused -> refused
      end
    end)

    stub(KubeMock, :merge, fn _conn, object, changes ->
      send(test, {:wrote, :merge, key(object)})
      # The changes replace a list, as a JSON merge patch does: deep_merge replaces non-maps.
      update(cluster, object["kind"], object["metadata"]["name"], &merged(&1, changes))
    end)

    stub(KubeMock, :delete, fn _conn, _api, kind, _namespace, name ->
      send(test, {:wrote, :delete, {kind, name}})
      Agent.update(cluster, &Map.delete(&1, {kind, name}))
    end)

    stub(KubeMock, :put_finalizers, fn _conn, _object, finalizers ->
      send(test, {:finalizers, finalizers})
      :ok
    end)

    stub(KubeMock, :apply_status, fn _conn, object ->
      send(test, {:status, object["status"]})
      :ok
    end)
  end
end
