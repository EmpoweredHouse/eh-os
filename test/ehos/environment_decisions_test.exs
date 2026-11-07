defmodule Ehos.EnvironmentDecisionsTest do
  # D-55 and D-58: creating and removing an environment are decisions, recorded allowed or refused,
  # and the EhosEnvironment object is written inside them.
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Environments
  alias Ehos.Environments.{ClusterMock, Environment}
  alias Ehos.Resources

  @moduletag evidence: "D-58"

  setup :verify_on_exit!

  setup do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    %{operator: Scope.for_person(operator)}
  end

  defp events(action),
    do: Repo.all(from e in Event, where: e.action == ^action, order_by: e.occurred_at)

  defp no_object(names \\ :any) do
    expect(ClusterMock, :environment_status, fn name ->
      assert names == :any or name in names
      {:error, :not_found}
    end)
  end

  defp written(test) do
    expect(ClusterMock, :apply_environment, fn environment ->
      send(test, {:applied, environment.name, environment.type})
      :ok
    end)
  end

  describe "creating an environment" do
    test "inserts it, writes its object, and records the decision", %{operator: operator} do
      no_object(["production-eu"])
      written(self())

      assert {:ok, %Environment{name: "production-eu", type: :production} = environment} =
               Ehos.EnvironmentLifecycle.create(operator, %{
                 "name" => "production-eu",
                 "type" => "production"
               })

      assert_received {:applied, "production-eu", :production}
      assert Environments.get_environment_by_name("production-eu").id == environment.id

      assert [event] = events("environment.create")
      assert event.outcome == :allowed
      assert event.actor_id == operator.person.id
      assert event.capability == "ehos.environment.manage"

      assert event.details == %{
               "environment_id" => environment.id,
               "name" => "production-eu",
               "type" => "production"
             }
    end

    # D-57: a production environment per region.
    @tag evidence: "D-57"
    test "a second production environment is created and recorded", %{operator: operator} do
      stub(ClusterMock, :environment_status, fn _name -> {:error, :not_found} end)
      stub(ClusterMock, :apply_environment, fn _environment -> :ok end)

      for name <- ["production-eu", "production-us"] do
        assert {:ok, %Environment{type: :production}} =
                 Ehos.EnvironmentLifecycle.create(operator, %{name: name, type: :production})
      end

      assert [%{outcome: :allowed}, %{outcome: :allowed}] = events("environment.create")
    end

    test "is refused, and recorded, without ehos.environment.manage" do
      person = person_fixture()
      bind_role(person, "ehos.application_administrator")

      assert {:error, :forbidden} =
               Ehos.EnvironmentLifecycle.create(Scope.for_person(person), %{
                 name: "uat",
                 type: "ephemeral"
               })

      assert Environments.get_environment_by_name("uat") == nil
      assert [%{outcome: :refused, reason: "forbidden"} = event] = events("environment.create")
      assert event.details == %{"name" => "uat", "type" => "ephemeral"}
    end

    test "is refused when nobody is signed in" do
      assert {:error, :forbidden} =
               Ehos.EnvironmentLifecycle.create(nil, %{name: "uat", type: "ephemeral"})

      assert [%{outcome: :refused, actor_id: nil}] = events("environment.create")
    end

    test "is refused for a name that is taken or invalid, before the cluster is asked", %{
      operator: operator
    } do
      environment_fixture(%{name: "staging"})

      for {name, message} <- [
            {"staging", "is already an environment's name"},
            {"Staging", "must be lowercase letters"},
            {String.duplicate("a", 55), "should be at most 54 character(s)"}
          ] do
        assert {:error, changeset} =
                 Ehos.EnvironmentLifecycle.create(operator, %{name: name, type: "production"})

        assert Enum.any?(errors_on(changeset).name, &(&1 =~ message))
      end

      assert [_, _, _] = events("environment.create")
      assert Enum.all?(events("environment.create"), &(&1.reason == "invalid"))
    end

    test "is refused while an object of that name is still being removed", %{operator: operator} do
      expect(ClusterMock, :environment_status, fn "staging" ->
        {:ok,
         %{
           type: "production",
           ready: true,
           reason: "Realised",
           message: nil,
           clamped: nil,
           deleting: true
         }}
      end)

      assert {:error, :being_removed} =
               Ehos.EnvironmentLifecycle.create(operator, %{name: "staging", type: "production"})

      assert Environments.get_environment_by_name("staging") == nil
      assert [%{outcome: :refused, reason: "being_removed"}] = events("environment.create")
    end

    test "writes over an object left by a creation that did not commit", %{operator: operator} do
      expect(ClusterMock, :environment_status, fn "staging" ->
        {:ok,
         %{
           type: "production",
           ready: true,
           reason: "Realised",
           message: nil,
           clamped: nil,
           deleting: false
         }}
      end)

      written(self())

      assert {:ok, _environment} =
               Ehos.EnvironmentLifecycle.create(operator, %{name: "staging", type: "production"})

      assert_received {:applied, "staging", :production}
    end

    test "is refused, changing nothing, when the API server refuses the object or cannot be reached",
         %{operator: operator} do
      # Asked before the write, and again after it timed out: the object is not there.
      expect(ClusterMock, :environment_status, 2, fn _name -> {:error, :not_found} end)
      expect(ClusterMock, :apply_environment, fn _environment -> {:error, :timeout} end)

      assert {:error, :cluster_refused} =
               Ehos.EnvironmentLifecycle.create(operator, %{name: "staging", type: "production"})

      assert Environments.get_environment_by_name("staging") == nil

      assert [%{outcome: :refused, reason: "cluster_refused", details: details}] =
               events("environment.create")

      assert details["cluster"] == "the Kubernetes API did not answer in time"

      expect(ClusterMock, :environment_status, fn _name ->
        {:error, {:forbidden, "ehosenvironments is forbidden"}}
      end)

      assert {:error, :cluster_refused} =
               Ehos.EnvironmentLifecycle.create(operator, %{name: "staging", type: "production"})
    end

    test "that timed out is decided by whether the object was written", %{operator: operator} do
      answers = :counters.new(1, [])

      stub(ClusterMock, :environment_status, fn _name ->
        :counters.add(answers, 1, 1)

        # Before the write there is none; after it timed out, the API server had made it.
        if :counters.get(answers, 1) == 1,
          do: {:error, :not_found},
          else:
            {:ok,
             %{
               type: "production",
               ready: :unknown,
               reason: nil,
               message: nil,
               clamped: nil,
               deleting: false
             }}
      end)

      expect(ClusterMock, :apply_environment, fn _environment -> {:error, :timeout} end)

      assert {:ok, _environment} =
               Ehos.EnvironmentLifecycle.create(operator, %{name: "staging", type: "production"})

      assert [%{outcome: :allowed}] = events("environment.create")
    end

    test "that timed out is refused when the object there is of another type", %{
      operator: operator
    } do
      answers = :counters.new(1, [])

      # A production object left by a creation that did not commit: not what this one wrote.
      stub(ClusterMock, :environment_status, fn _name ->
        :counters.add(answers, 1, 1)

        if :counters.get(answers, 1) == 1,
          do: {:error, :not_found},
          else:
            {:ok,
             %{
               type: "ephemeral",
               ready: true,
               reason: nil,
               message: nil,
               clamped: nil,
               deleting: false
             }}
      end)

      expect(ClusterMock, :apply_environment, fn _environment -> {:error, :timeout} end)

      assert {:error, :cluster_refused} =
               Ehos.EnvironmentLifecycle.create(operator, %{name: "staging", type: "production"})
    end

    test "by the release command needs no signed-in person" do
      no_object()
      written(self())

      assert {:ok, _environment} =
               Ehos.EnvironmentLifecycle.create(Scope.release(), %{
                 name: "production",
                 type: "production"
               })

      assert [%{outcome: :allowed, via: :release, actor_id: nil}] = events("environment.create")
    end
  end

  # D-63: an environment is checked against the applications that already have a database, so a
  # name PostgreSQL would cut is refused where it is chosen.
  describe "creating an environment beside an application with a database" do
    setup %{operator: operator} do
      # `ehos_` and 40 characters and `_` leave the environment 11 of the schema's 57.
      application = Repo.insert!(%Applications.Application{name: String.duplicate("a", 40)})
      home = environment_fixture(%{type: "production", name: "p"})

      {:ok, _binding} =
        Resources.bind_application(operator, home, application, resource_fixture())

      %{application: application}
    end

    test "is refused, and recorded, when the application's schema would be too long in it", c do
      name = String.duplicate("e", 12)

      assert {:error, :schema_too_long} =
               Ehos.EnvironmentLifecycle.create(c.operator, %{name: name, type: "production"})

      assert Environments.get_environment_by_name(name) == nil

      assert [%{outcome: :refused, reason: "schema_too_long"} = event] =
               events("environment.create")

      assert event.details["too_long"] == ["ehos_#{c.application.name}_#{name}"]
      assert event.details["longest_name"] == 11
    end

    test "is allowed with a name one character shorter", c do
      no_object()
      written(self())

      assert {:ok, %Environment{}} =
               Ehos.EnvironmentLifecycle.create(c.operator, %{
                 name: String.duplicate("e", 11),
                 type: "production"
               })

      assert Resources.longest_environment_name() == 11
    end
  end

  describe "removing an environment" do
    test "marks it removed, deletes its object, and records the decision", %{operator: operator} do
      environment = environment_fixture(%{name: "review-7"})

      expect(ClusterMock, :delete_environment, fn "review-7" -> :ok end)

      assert {:ok, %Environment{removed_at: %DateTime{}}} =
               Ehos.EnvironmentLifecycle.remove(operator, environment, environment.name)

      assert Environments.get_environment_by_name("review-7") == nil
      assert Environments.get_environment(environment.id) == nil
      refute environment.id in Enum.map(Environments.list_environments(), & &1.id)
      assert Repo.get!(Environment, environment.id).removed_at

      assert [%{outcome: :allowed, capability: "ehos.environment.manage"} = event] =
               events("environment.remove")

      assert event.details["environment_id"] == environment.id
    end

    test "frees its name once its object is gone", %{operator: operator} do
      environment = environment_fixture(%{name: "review-8"})
      stub(ClusterMock, :delete_environment, fn _name -> :ok end)
      {:ok, _removed} = Ehos.EnvironmentLifecycle.remove(operator, environment, environment.name)

      no_object(["review-8"])
      written(self())

      assert {:ok, again} =
               Ehos.EnvironmentLifecycle.create(operator, %{name: "review-8", type: "production"})

      assert again.id != environment.id
      assert Environments.get_environment_by_name("review-8").id == again.id
    end

    # D-133: an ephemeral environment is taken down whole, so these are refused in production.
    test "is refused while a role binding names it" do
      environment = environment_fixture(%{type: "production"})
      remover = admin()
      version = submit_manifest!(remover.person)

      bind_role(
        person_fixture(),
        "ehos.application_administrator",
        {:application, version.application_id, environment.id}
      )

      assert {:error, :in_use} =
               Ehos.EnvironmentLifecycle.remove(remover, environment, environment.name)

      assert Environments.get_environment(environment.id)

      assert [%{outcome: :refused, reason: "in_use", details: %{"named_by" => ["role_bindings"]}}] =
               events("environment.remove")
    end

    test "is refused while a version is in force there" do
      environment = environment_fixture(%{type: "production"})
      admin = admin()
      {:ok, _in_force} = put_in_force(admin, submit_manifest!(admin.person), environment)

      assert {:error, :in_use} =
               Ehos.EnvironmentLifecycle.remove(admin, environment, environment.name)

      assert [%{details: %{"named_by" => ["versions_in_force"]}}] = events("environment.remove")
    end

    @tag evidence: "D-54"
    test "is refused while a resource binding names it" do
      environment = environment_fixture(%{type: "production"})
      default_binding_fixture(environment, resource_fixture(serves: :production))

      assert {:error, :in_use} =
               Ehos.EnvironmentLifecycle.remove(admin(), environment, environment.name)

      assert [%{details: %{"named_by" => ["resource_bindings"]}}] = events("environment.remove")
    end

    test "is refused without ehos.environment.manage, and when already removed", %{
      operator: operator
    } do
      environment = environment_fixture()
      person = person_fixture()

      assert {:error, :forbidden} =
               Ehos.EnvironmentLifecycle.remove(
                 Scope.for_person(person),
                 environment,
                 environment.name
               )

      stub(ClusterMock, :delete_environment, fn _name -> :ok end)
      {:ok, _removed} = Ehos.EnvironmentLifecycle.remove(operator, environment, environment.name)

      assert {:error, :not_found} =
               Ehos.EnvironmentLifecycle.remove(operator, environment, environment.name)

      assert [
               %{outcome: :refused, reason: "forbidden"},
               %{outcome: :allowed},
               %{outcome: :refused, reason: "not_found"}
             ] = events("environment.remove")
    end

    test "whose deletion timed out is decided by whether the object is going", %{
      operator: operator
    } do
      going = environment_fixture()
      staying = environment_fixture()

      stub(ClusterMock, :delete_environment, fn _name -> {:error, :timeout} end)

      stub(ClusterMock, :environment_status, fn
        name when name == going.name ->
          {:ok,
           %{
             type: "production",
             ready: true,
             reason: "Realised",
             message: nil,
             clamped: nil,
             deleting: true
           }}

        _staying ->
          {:ok,
           %{
             type: "production",
             ready: true,
             reason: "Realised",
             message: nil,
             clamped: nil,
             deleting: false
           }}
      end)

      assert {:ok, _removed} = Ehos.EnvironmentLifecycle.remove(operator, going, going.name)

      assert {:error, :cluster_refused} =
               Ehos.EnvironmentLifecycle.remove(operator, staying, staying.name)

      refute Repo.get!(Environment, staying.id).removed_at
    end

    test "is refused, leaving the row, when the API server refuses the deletion", %{
      operator: operator
    } do
      environment = environment_fixture()

      expect(ClusterMock, :delete_environment, fn _name ->
        {:error, {:forbidden, "cannot delete"}}
      end)

      assert {:error, :cluster_refused} =
               Ehos.EnvironmentLifecycle.remove(operator, environment, environment.name)

      refute Repo.get!(Environment, environment.id).removed_at
    end

    test "leaves it out of every choice of scope, and refuses binding a role there", %{
      operator: operator
    } do
      environment = environment_fixture()
      stub(ClusterMock, :delete_environment, fn _name -> :ok end)
      admin = admin()
      version = submit_manifest!(admin.person)
      {:ok, _removed} = Ehos.EnvironmentLifecycle.remove(operator, environment, environment.name)

      refute Enum.any?(Ehos.RoleBindings.scope_options(admin), fn {_label, scope} ->
               match?({:application, _, id} when id == environment.id, scope)
             end)

      assert {:error, :not_found} = Applications.put_version_in_force(admin, version, environment)
    end
  end

  test "the name bounds what the operator makes from it: at most 54 characters" do
    assert Environment.max_name_length() == 54
    assert String.length("ehos-env-" <> String.duplicate("a", 54)) == 63
  end

  defp admin do
    person = person_fixture()
    bind_role(person, "ehos.administrator")
    Scope.for_person(person)
  end
end
