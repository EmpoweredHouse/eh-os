defmodule Ehos.Environments.TeardownTest do
  # D-100: an ephemeral environment that belongs to an application is taken down whole, whether a
  # person removes it or it expires: its deployments withdrawn, what names it deleted, its objects
  # deleted once that commits, its resource bindings once no object names their schemas, and its
  # record, deployments and workloads kept.
  #
  # Not async: it makes the installation's default template, which is unique (see
  # Ehos.Environments.TemplatesTest).
  use Ehos.DataCase, async: false

  import Ehos.OpenBao
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.VersionInForce
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Deployments
  alias Ehos.Deployments.Cluster, as: DeploymentsCluster
  alias Ehos.Deployments.Deployment
  alias Ehos.EnvironmentLifecycle
  alias Ehos.EnvironmentLifecycle.Expirer
  alias Ehos.Environments
  alias Ehos.Environments.{ClusterMock, Environment, Ephemeral, Templates}
  alias Ehos.Resources.Binding

  @moduletag evidence: "D-100"

  @digest "sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    stub(ClusterMock, :environment_status, fn _name -> {:error, :not_found} end)
    stub(ClusterMock, :apply_environment, fn _environment -> :ok end)

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    {:ok, template} = Templates.create(admin, %{"name" => "standard", "default" => true})

    {:ok, _} =
      Ehos.Resources.bind_template(admin, template, resource_fixture(serves: :non_production))

    version = submit_manifest!(administrator)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)

    deployer = person_fixture()
    bind_role(deployer, "ehos.application_administrator", {:application, application.id})

    %{
      admin: admin,
      deployer: Scope.for_person(deployer),
      application: application,
      version: version
    }
  end

  defp events(action),
    do: Repo.all(from e in Event, where: e.action == ^action, order_by: e.occurred_at)

  # An ephemeral environment of the application with everything that can name it: a version in
  # force, a deployment that may be in force and one before it, a role bound there, the
  # application's own binding, used, and agreements.
  defp populated!(c, name, attrs \\ %{}) do
    {:ok, environment} =
      Ehos.EnvironmentLifecycle.create_ephemeral(
        c.deployer,
        Map.merge(%{"name" => name, "application" => c.application.name}, attrs)
      )

    {:ok, _} = put_in_force(c.admin, c.version, environment)
    object = "#{c.application.name}-#{name}"

    for state <- [:superseded, :active] do
      Repo.insert!(%Deployment{
        application_id: c.application.id,
        environment_id: environment.id,
        manifest_version_id: c.version.id,
        image: "ghcr.io/empoweredhouse/office@" <> @digest,
        image_digest: @digest,
        manifest_digest: c.version.digest,
        authority_digest: @digest,
        names: [],
        object: object,
        state: state,
        deployed_by_id: c.admin.person.id
      })
    end

    bind_role(
      person_fixture(),
      "ehos.audit.read",
      {:application, c.application.id, environment.id}
    )

    Repo.update_all(
      from(b in Binding, where: b.environment_id == ^environment.id),
      set: [
        application_id: c.application.id,
        schema: "ehos_#{c.application.name}_#{String.replace(name, "-", "_")}",
        used_at: DateTime.utc_now(:second)
      ]
    )

    Repo.insert!(%Ehos.People.Agreement{
      application_id: c.application.id,
      environment_id: environment.id,
      agreed_by_id: c.admin.person.id
    })

    Repo.insert!(%Ehos.Mail.Agreement{
      application_id: c.application.id,
      environment_id: environment.id,
      level: :internal,
      agreed_by_id: c.admin.person.id
    })

    {environment, object}
  end

  defp named(environment) do
    for schema <- [
          VersionInForce,
          RoleBinding,
          Binding,
          Ehos.People.Agreement,
          Ehos.Mail.Agreement
        ],
        Repo.exists?(from r in schema, where: r.environment_id == ^environment.id),
        do: schema
  end

  # The cluster's objects as the teardown lists them: `object`, written by the newest of
  # `environment`'s deployments.
  defp listing(environment, object) do
    newest =
      Repo.one!(
        from d in Deployment,
          where: d.environment_id == ^environment.id,
          order_by: [desc: d.inserted_at, desc: d.id],
          limit: 1,
          select: d.id
      )

    stub(Ehos.Deployments.ClusterMock, :deployment_objects, fn ->
      {:ok, %{object => %{"metadata" => %{}, "spec" => %{"deployment" => newest}}}}
    end)
  end

  describe "removing an ephemeral environment" do
    test "withdraws its deployments, deletes what names it and then its objects, and keeps the record",
         c do
      {environment, object} = populated!(c, "pr-1")
      listing(environment, object)
      test = self()

      expect(ClusterMock, :delete_environment, fn "pr-1" ->
        send(test, :deleted_environment)
        :ok
      end)

      # After the decision's commit: a rollback cannot leave data dropped for nothing.
      expect(Ehos.Deployments.ClusterMock, :delete_deployment, fn name ->
        refute Repo.in_transaction?()
        send(test, {:deleted_deployment, name})
        :ok
      end)

      assert {:ok, %Environment{removed_at: %DateTime{}}} =
               EnvironmentLifecycle.remove(c.deployer, environment, "pr-1")

      assert_received :deleted_environment
      assert_received {:deleted_deployment, ^object}

      # The resource binding stays, so no other binding takes the schema's name while the
      # operator drops it.
      assert named(environment) == [Binding]

      assert [:superseded, :withdrawn] =
               Repo.all(
                 from d in Deployment,
                   where: d.environment_id == ^environment.id,
                   order_by: d.inserted_at,
                   select: d.state
               )

      assert [%Event{outcome: :allowed, details: details}] = events("environment.remove")

      assert details["deleted"] == %{
               "versions_in_force" => 1,
               "role_bindings" => 1,
               "people_agreements" => 1,
               "mail_agreements" => 1
             }

      assert [_withdrawn] = details["withdrawn"]
      assert details["schemas"] == ["ehos_#{c.application.name}_pr_1"]
    end

    test "deletes the object a deployment that failed wrote, though none was in force", c do
      {environment, object} = populated!(c, "pr-12")
      test = self()

      Repo.update_all(from(d in Deployment, where: d.environment_id == ^environment.id),
        set: [state: :failed]
      )

      listing(environment, object)

      expect(ClusterMock, :delete_environment, fn "pr-12" -> :ok end)

      expect(Ehos.Deployments.ClusterMock, :delete_deployment, fn name ->
        send(test, {:deleted_deployment, name})
        :ok
      end)

      assert {:ok, %Environment{}} =
               EnvironmentLifecycle.remove(c.deployer, environment, "pr-12")

      assert_received {:deleted_deployment, ^object}
    end

    # `<application>-<environment>` is another pair's too: the object of that name may be held by
    # a live deployment elsewhere now, which is never deleted for this teardown.
    test "never deletes an object of its name that another environment's deployment wrote", c do
      {environment, object} = populated!(c, "pr-13")
      {elsewhere, _object} = populated!(c, "pr-14")
      listing(elsewhere, object)

      expect(ClusterMock, :delete_environment, fn "pr-13" -> :ok end)

      stub(Ehos.Deployments.ClusterMock, :delete_deployment, fn name ->
        flunk("deleted #{name}")
      end)

      assert {:ok, %Environment{}} =
               EnvironmentLifecycle.remove(c.deployer, environment, "pr-13")
    end

    test "leaves its objects to the next pass when they cannot be listed", c do
      {environment, _object} = populated!(c, "pr-15")
      stub(Ehos.Deployments.ClusterMock, :deployment_objects, fn -> {:error, :timeout} end)

      stub(Ehos.Deployments.ClusterMock, :delete_deployment, fn name ->
        flunk("deleted #{name}")
      end)

      expect(ClusterMock, :delete_environment, fn "pr-15" -> :ok end)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:ok, %Environment{}} =
                   EnvironmentLifecycle.remove(c.deployer, environment, "pr-15")
        end)

      assert log =~ "The deployment objects were not listed"
    end

    test "changes nothing when the cluster refuses the environment's deletion", c do
      {environment, _object} = populated!(c, "pr-2")

      expect(ClusterMock, :delete_environment, fn "pr-2" -> {:error, :forbidden} end)

      assert {:error, :cluster_refused} =
               EnvironmentLifecycle.remove(c.deployer, environment, "pr-2")

      assert Environments.get_environment_by_name("pr-2")
      assert length(named(environment)) == 5
      refute Repo.exists?(from d in Deployment, where: d.state == :withdrawn)
    end

    test "stands when the cluster refuses a deployment's deletion after it, which a pass retries",
         c do
      {environment, object} = populated!(c, "pr-9")
      listing(environment, object)

      expect(ClusterMock, :delete_environment, fn "pr-9" -> :ok end)

      expect(Ehos.Deployments.ClusterMock, :delete_deployment, fn ^object ->
        {:error, :timeout}
      end)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:ok, %Environment{}} =
                   EnvironmentLifecycle.remove(c.deployer, environment, "pr-9")
        end)

      assert log =~ "The deployment object #{object} was not deleted"
      refute Environments.get_environment_by_name("pr-9")
    end

    test "a production one is still refused while a deployment may be in force", c do
      production = environment_fixture(%{type: "production", name: "eu"})
      {:ok, _} = put_in_force(c.admin, c.version, production)

      assert {:error, :in_use} = EnvironmentLifecycle.remove(c.admin, production, "eu")
    end
  end

  describe "an ephemeral environment of no application" do
    @describetag evidence: "D-133"

    # One the release command makes, with a deployment in force of each application given.
    defp shared!(name, versions, attrs \\ %{}) do
      {:ok, environment} =
        Ehos.EnvironmentLifecycle.create(
          Scope.release(),
          Map.merge(%{name: name, type: "ephemeral"}, attrs)
        )

      for version <- versions do
        Repo.insert!(%Deployment{
          application_id: version.application_id,
          environment_id: environment.id,
          manifest_version_id: version.id,
          image: "ghcr.io/empoweredhouse/office@" <> @digest,
          image_digest: @digest,
          manifest_digest: version.digest,
          authority_digest: @digest,
          names: [],
          object: "object-#{version.application_id}",
          state: :active,
          deployed_by_id: version.submitted_by_id
        })
      end

      environment
    end

    defp states(environment),
      do:
        Repo.all(
          from d in Deployment, where: d.environment_id == ^environment.id, select: d.state
        )

    defp second_version(c),
      do: submit_manifest!(c.admin.person, rename_manifest(manifest_fixture(), "atlas"))

    test "is taken down whole by whoever holds ehos.environment.manage, every application's deployment withdrawn",
         c do
      environment = shared!("uat", [c.version, second_version(c)])
      stub(Ehos.Deployments.ClusterMock, :deployment_objects, fn -> {:ok, %{}} end)
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      # A deployer of one of its applications may not clear the other's.
      refute Environments.remove?(c.deployer, environment)

      assert {:error, :forbidden} =
               EnvironmentLifecycle.remove(c.deployer, environment, "uat")

      assert states(environment) == [:active, :active]

      expect(ClusterMock, :delete_environment, fn "uat" -> :ok end)
      operator = Scope.for_person(operator)
      assert Environments.remove?(operator, environment)

      assert {:ok, %Environment{removed_at: %DateTime{}}} =
               EnvironmentLifecycle.remove(operator, environment, "uat")

      assert states(environment) == [:withdrawn, :withdrawn]

      assert [
               %Event{outcome: :refused, reason: "forbidden"},
               %Event{outcome: :allowed, capability: "ehos.environment.manage"} = allowed
             ] = events("environment.remove")

      assert allowed.application_id == nil
      assert [_, _] = allowed.details["withdrawn"]
      assert length(allowed.details["applications"]) == 2
    end

    test "made by the release command, expires, and is taken down when due", c do
      environment = shared!("uat", [c.version], %{expires_in: 3600})
      stub(Ehos.Deployments.ClusterMock, :deployment_objects, fn -> {:ok, %{}} end)

      assert DateTime.diff(environment.expires_at, DateTime.utc_now()) in 3590..3600

      assert [%Event{details: %{"expires_at" => expires_at}}] =
               Enum.filter(events("environment.create"), &(&1.details["name"] == "uat"))

      assert expires_at == DateTime.to_iso8601(environment.expires_at)

      expect(ClusterMock, :delete_environment, fn "uat" -> :ok end)

      assert [{"uat", {:ok, %Environment{}}}] =
               EnvironmentLifecycle.expire_due(DateTime.add(environment.expires_at, 60))

      assert states(environment) == [:withdrawn]

      assert [%Event{outcome: :allowed, via: :governance, application_id: nil} = event] =
               events("environment.expire")

      assert [_withdrawn] = event.details["withdrawn"]
    end

    test "gets the installation's default expiry, and one made before it, none, never expires",
         c do
      environment = shared!("uat", [])
      default_hours = Ephemeral.settings().default_hours

      assert_in_delta DateTime.diff(environment.expires_at, DateTime.utc_now()),
                      default_hours * 3600,
                      5

      older = Repo.insert!(%Environment{name: "older", type: :ephemeral})
      _ = shared!("staging", [c.version])

      far = DateTime.add(DateTime.utc_now(), 400 * 24 * 3600)
      expect(ClusterMock, :delete_environment, 2, fn _name -> :ok end)
      stub(Ehos.Deployments.ClusterMock, :deployment_objects, fn -> {:ok, %{}} end)

      assert ["staging", "uat"] =
               far
               |> EnvironmentLifecycle.expire_due()
               |> Enum.map(&elem(&1, 0))
               |> Enum.sort()

      assert Environments.get_environment_by_name(older.name)
    end
  end

  # #503: a secret names an environment as a binding does.
  describe "an environment's secrets" do
    @describetag evidence: "D-103"

    test "go with an ephemeral one, in OpenBao and in EHOS, so a new one of its name starts with none",
         c do
      stub_openbao()
      {environment, object} = populated!(c, "pr-3")
      listing(environment, object)
      stub(ClusterMock, :delete_environment, fn "pr-3" -> :ok end)
      stub(Ehos.Deployments.ClusterMock, :delete_deployment, fn _name -> :ok end)

      {:ok, _} =
        Deployments.set_secret(
          c.admin,
          c.application.name,
          {:environment, "pr-3"},
          "key",
          "value"
        )

      assert {:ok, _removed} = EnvironmentLifecycle.remove(c.deployer, environment, "pr-3")

      path = "environments/pr-3/#{c.application.name}/key"
      assert_received {:openbao, :delete, ^path}
      assert Repo.all(Ehos.Secrets.Secret) == []
    end

    test "go with an ephemeral one though OpenBao does not answer, queued until it does", c do
      stub_openbao()
      mock_delete_unanswered()
      {environment, object} = populated!(c, "pr-4")
      listing(environment, object)
      stub(ClusterMock, :delete_environment, fn "pr-4" -> :ok end)
      stub(Ehos.Deployments.ClusterMock, :delete_deployment, fn _name -> :ok end)

      {:ok, _} =
        Deployments.set_secret(
          c.admin,
          c.application.name,
          {:environment, "pr-4"},
          "key",
          "value"
        )

      assert {:ok, _removed} = EnvironmentLifecycle.remove(c.deployer, environment, "pr-4")
      assert Repo.all(Ehos.Secrets.Secret) == []
      path = "environments/pr-4/#{c.application.name}/key"
      assert [%Ehos.Secrets.Deletion{path: ^path}] = Repo.all(Ehos.Secrets.Deletion)

      # The poller's next pass, once OpenBao answers.
      stub_openbao()
      assert Ehos.Secrets.purge_pending() == [path]
      assert Repo.all(Ehos.Secrets.Deletion) == []
    end

    test "go with an ephemeral one without its request purging other environments' queue", c do
      stub_openbao()
      {environment, object} = populated!(c, "pr-6")
      listing(environment, object)
      stub(ClusterMock, :delete_environment, fn "pr-6" -> :ok end)
      stub(Ehos.Deployments.ClusterMock, :delete_deployment, fn _name -> :ok end)
      # Another's, queued while OpenBao did not answer: the poller's to purge.
      :ok = Ehos.Secrets.queued(["environments/pr-60/#{c.application.name}/key"])

      {:ok, _} =
        Deployments.set_secret(
          c.admin,
          c.application.name,
          {:environment, "pr-6"},
          "key",
          "value"
        )

      assert {:ok, _removed} = EnvironmentLifecycle.remove(c.deployer, environment, "pr-6")

      path = "environments/pr-6/#{c.application.name}/key"
      assert_received {:openbao, :delete, ^path}
      refute_received {:openbao, :delete, _other}
      assert [%{path: "environments/pr-60/" <> _}] = Repo.all(Ehos.Secrets.Deletion)
    end

    test "refuse a production one's removal until they are deleted", c do
      stub_openbao()
      production = environment_fixture(%{type: "production", name: "eu"})

      {:ok, _} =
        Deployments.set_secret(c.admin, c.application.name, {:environment, "eu"}, "key", "v")

      assert {:error, :in_use} = EnvironmentLifecycle.remove(c.admin, production, "eu")

      {:ok, _} =
        Deployments.delete_secret(c.admin, c.application.name, {:environment, "eu"}, "key")

      stub(ClusterMock, :delete_environment, fn "eu" -> :ok end)
      assert {:ok, _} = EnvironmentLifecycle.remove(c.admin, production, "eu")
    end
  end

  describe "an ephemeral environment's expiry" do
    test "takes down those past it, as EHOS's own decision, and leaves the others", c do
      {due, _object} = populated!(c, "pr-3", %{"expires_in" => 3600})
      _later = populated!(c, "pr-4", %{"expires_in" => 7200})

      expect(ClusterMock, :delete_environment, fn "pr-3" -> :ok end)

      later = DateTime.add(due.expires_at, 60)
      assert [{"pr-3", {:ok, %Environment{}}}] = EnvironmentLifecycle.expire_due(later)

      assert Environments.get_environment_by_name("pr-3") == nil
      assert Environments.get_environment_by_name("pr-4")

      assert [%Event{outcome: :allowed, via: :governance, actor_id: nil} = event] =
               events("environment.expire")

      assert event.application_id == c.application.id
      assert event.details["withdrawn"] != []
    end

    test "leaves one extended meanwhile, and refuses one removed meanwhile", c do
      {environment, _object} = populated!(c, "pr-5", %{"expires_in" => 3600})

      # Asked about a moment before its expiry, as a pass that read it before an extension is.
      assert {:error, :extended} =
               EnvironmentLifecycle.expire(
                 environment,
                 DateTime.add(environment.expires_at, -1)
               )

      assert Environments.get_environment_by_name("pr-5")

      expect(ClusterMock, :delete_environment, fn "pr-5" -> :ok end)
      {:ok, _} = EnvironmentLifecycle.remove(c.deployer, environment, "pr-5")

      assert {:error, :not_found} =
               EnvironmentLifecycle.expire(
                 environment,
                 DateTime.add(environment.expires_at, 60)
               )
    end

    test "the expirer's pass is the same, and logs what it could not take down", c do
      {environment, _object} = populated!(c, "pr-6", %{"expires_in" => 3600})

      Repo.update_all(
        from(e in Environment, where: e.id == ^environment.id),
        set: [expires_at: DateTime.add(DateTime.utc_now(:second), -60)]
      )

      expect(ClusterMock, :delete_environment, fn "pr-6" -> {:error, :forbidden} end)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert [{"pr-6", {:error, :cluster_refused}}] = Expirer.pass()
        end)

      assert log =~ "pr-6 was not taken down"
      assert Environments.get_environment_by_name("pr-6")
    end
  end

  describe "the expirer" do
    test "passes on its own, every interval, and takes down what is due", c do
      {environment, _object} = populated!(c, "pr-8", %{"expires_in" => 3600})

      Repo.update_all(
        from(e in Environment, where: e.id == ^environment.id),
        set: [expires_at: DateTime.add(DateTime.utc_now(:second), -60)]
      )

      expect(ClusterMock, :delete_environment, fn "pr-8" -> :ok end)
      # The application starts none in tests: this one is the test's own.
      refute Process.whereis(Expirer)

      start_supervised!({Expirer, name: :test_expirer, interval: 20})

      assert Enum.find_value(1..100, fn _attempt ->
               Process.sleep(20)
               Environments.get_environment_by_name("pr-8") == nil
             end)
    end
  end

  describe "deleting an environment's deployment objects" do
    test "deletes a removed environment's, and nothing of one that is not removed", c do
      {environment, object} = populated!(c, "pr-9")
      listing(environment, object)
      test = self()

      stub(Ehos.Deployments.ClusterMock, :delete_deployment, fn name ->
        send(test, {:deleted_deployment, name})
        :ok
      end)

      assert Deployments.delete_environment_objects(environment.id) == :ok
      refute_received {:deleted_deployment, _name}

      Repo.update_all(from(e in Environment, where: e.id == ^environment.id),
        set: [removed_at: DateTime.utc_now(:second)]
      )

      assert Deployments.delete_environment_objects(environment.id) == :ok
      assert_received {:deleted_deployment, ^object}
    end
  end

  describe "whether a deployment object names an environment" do
    test "answers for any object naming it, deleting or not, and passes on a listing that failed" do
      stub(Ehos.Deployments.ClusterMock, :deployment_objects, fn ->
        {:ok,
         %{
           "office-pr-1" => %{
             "metadata" => %{"deletionTimestamp" => "2026-11-07T00:00:00Z"},
             "spec" => %{"environment" => "pr-1"}
           }
         }}
      end)

      assert Deployments.any_object_in("pr-1") == {:ok, true}
      assert Deployments.any_object_in("pr-2") == {:ok, false}

      stub(Ehos.Deployments.ClusterMock, :deployment_objects, fn -> {:error, :timeout} end)
      assert Deployments.any_object_in("pr-1") == {:error, :timeout}
    end
  end

  describe "settling teardowns the cluster has not caught up with" do
    setup c do
      expect(ClusterMock, :delete_environment, fn _name -> :ok end)
      stub(Ehos.Deployments.ClusterMock, :delete_deployment, fn _name -> {:error, :timeout} end)
      {environment, object} = populated!(c, "pr-10")

      ExUnit.CaptureLog.capture_log(fn ->
        {:ok, _} = EnvironmentLifecycle.remove(c.deployer, environment, "pr-10")
      end)

      withdrawn =
        Repo.one!(
          from d in Deployment,
            where: d.environment_id == ^environment.id and d.state == :withdrawn,
            select: d.id
        )

      %{
        environment: environment,
        object: object,
        withdrawn: withdrawn,
        schema: "ehos_#{c.application.name}_pr_10"
      }
    end

    defp later, do: DateTime.add(DateTime.utc_now(), 120)

    defp listed(c, metadata \\ %{}),
      do: %{
        c.object => %{
          "metadata" => metadata,
          "spec" => %{"deployment" => c.withdrawn, "data" => %{"schema" => c.schema}}
        }
      }

    test "deletes a withdrawn deployment's object still there, but not one being deleted", c do
      test = self()

      expect(Ehos.Deployments.ClusterMock, :delete_deployment, fn name ->
        send(test, {:deleted_deployment, name})
        :ok
      end)

      assert %{objects: [object], bindings: 0} = Deployments.settle_teardowns(listed(c))
      assert object == c.object
      assert_received {:deleted_deployment, ^object}

      deleting = listed(c, %{"deletionTimestamp" => "2026-10-14T10:00:00Z"})
      assert %{objects: [], bindings: 0} = Deployments.settle_teardowns(deleting)
      refute_received {:deleted_deployment, _}
    end

    # The removed environment's name comes back: the same application deployed in a new one of
    # that name writes an object of the same name, which is never taken for the old one's.
    test "never deletes the object of a deployment in a new environment of the same name", c do
      # Once the old object is gone its binding is released, and the name and schema are free.
      assert %{bindings: 1} = Deployments.settle_teardowns(%{}, later())
      stub(Ehos.Deployments.ClusterMock, :deployment_objects, fn -> {:ok, %{}} end)
      {_again, _object} = populated!(c, "pr-10")

      active =
        Repo.one!(
          from d in Deployment,
            join: e in assoc(d, :environment),
            where: e.name == "pr-10" and is_nil(e.removed_at) and d.state == :active,
            select: d.id
        )

      test = self()

      stub(Ehos.Deployments.ClusterMock, :delete_deployment, fn name ->
        send(test, {:deleted_deployment, name})
        :ok
      end)

      objects = put_in(listed(c), [c.object, "spec", "deployment"], active)
      assert %{objects: []} = Deployments.settle_teardowns(objects)
      refute_received {:deleted_deployment, _}
    end

    test "keeps the resource binding while an object names its schema, and then deletes it", c do
      deleting = listed(c, %{"deletionTimestamp" => "2026-10-14T10:00:00Z"})

      assert %{bindings: 0} = Deployments.settle_teardowns(deleting, later())
      assert named(c.environment) == [Binding]

      # A listing made within a minute of the teardown may miss an object a write that passed its
      # check before the teardown is still making: the binding stays until a later listing.
      assert %{bindings: 0} = Deployments.settle_teardowns(%{})
      assert named(c.environment) == [Binding]

      assert %{objects: [], bindings: 1} = Deployments.settle_teardowns(%{}, later())
      assert named(c.environment) == []
    end

    test "never deletes a binding of an environment that is not removed", c do
      {kept, _object} = populated!(c, "pr-11")

      assert %{bindings: 0} = Deployments.settle_teardowns(listed(c), later())

      Deployments.settle_teardowns(%{}, later())
      assert Binding in named(kept)
    end
  end

  describe "a name" do
    test "comes back only once every deployment object that named it is gone", c do
      expect(Ehos.Deployments.ClusterMock, :deployment_objects, fn ->
        {:ok, %{"office-pr-7" => %{"spec" => %{"environment" => "pr-7"}}}}
      end)

      assert {:error, :being_removed} =
               Ehos.EnvironmentLifecycle.create_ephemeral(c.deployer, %{
                 "name" => "pr-7",
                 "application" => c.application.name
               })
    end
  end

  describe "an ephemeral deployment's spec" do
    test "asks its data dropped, and a production one never does" do
      runtime = %EhosYaml{
        version: "ehos.yaml/v3",
        serves: [],
        health: %EhosYaml.Health{port: 4001, ready: "/r", live: "/l"},
        database: %EhosYaml.Database{engine: "postgres"}
      }

      deployment = %{
        application: "ledger",
        environment: "pr-1",
        image: "ghcr.io/empoweredhouse/ledger@" <> @digest,
        runtime: runtime,
        data: %{resource: "trials", schema: "ehos_ledger_pr_1", reclaim: true},
        seed: nil
      }

      id = Ecto.UUID.generate()

      assert DeploymentsCluster.spec(deployment, id)["data"]["reclaim"] == "delete"

      production = %{deployment | data: %{deployment.data | reclaim: false}}
      refute Map.has_key?(DeploymentsCluster.spec(production, id)["data"], "reclaim")
    end
  end

  # OpenBao takes the value written, and does not answer a deletion.
  defp mock_delete_unanswered,
    do:
      stub(Ehos.Cluster.SecretStoreMock, :delete, fn _session, _path -> {:error, :unavailable} end)
end
