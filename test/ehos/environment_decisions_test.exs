defmodule Ehos.EnvironmentDecisionsTest do
  # D-55 and D-58: creating and removing an environment are decisions, recorded allowed or refused,
  # and the EhosEnvironment object is written inside them.
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Ehos.ClusterMocks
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

  describe "creating an environment" do
    test "inserts it, writes its object, and records the decision", %{operator: operator} do
      mock_environment_status_not_found_once(["production-eu"])
      mock_apply_environment_reported_once()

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
      mock_environment_status_not_found()
      mock_apply_environment_ok()

      for name <- ["production-eu", "production-us"] do
        assert {:ok, %Environment{type: :production}} =
                 Ehos.EnvironmentLifecycle.create(operator, %{name: name, type: :production})
      end

      assert [%{outcome: :allowed}, %{outcome: :allowed}] = events("environment.create")
    end

    test "is refused, and recorded, without ehos.environment.manage" do
      person = person_fixture()
      bind_role(person, "ehos.application_administrator")

      assert Ehos.EnvironmentLifecycle.create(Scope.for_person(person), %{
               name: "uat",
               type: "ephemeral"
             }) == {:error, :forbidden}

      assert Environments.get_environment_by_name("uat") == nil
      assert [%{outcome: :refused, reason: "forbidden"} = event] = events("environment.create")
      assert event.details == %{"name" => "uat", "type" => "ephemeral"}
    end

    test "is refused when nobody is signed in" do
      assert Ehos.EnvironmentLifecycle.create(nil, %{name: "uat", type: "ephemeral"}) ==
               {:error, :forbidden}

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
      mock_environment_status_once(
        "staging",
        {:ok,
         %{
           type: "production",
           ready: true,
           reason: "Realised",
           message: nil,
           clamped: nil,
           deleting: true,
           delivery: [],
           parked: %{
             count: 0,
             counts: nil,
             full: false,
             unseen: 0,
             messages: [],
             lost: [],
             requested: []
           }
         }}
      )

      assert Ehos.EnvironmentLifecycle.create(operator, %{name: "staging", type: "production"}) ==
               {:error, :being_removed}

      assert Environments.get_environment_by_name("staging") == nil
      assert [%{outcome: :refused, reason: "being_removed"}] = events("environment.create")
    end

    test "writes over an object left by a creation that did not commit", %{operator: operator} do
      mock_environment_status_once(
        "staging",
        {:ok,
         %{
           type: "production",
           ready: true,
           reason: "Realised",
           message: nil,
           clamped: nil,
           deleting: false,
           delivery: [],
           parked: %{
             count: 0,
             counts: nil,
             full: false,
             unseen: 0,
             messages: [],
             lost: [],
             requested: []
           }
         }}
      )

      mock_apply_environment_reported_once()

      assert {:ok, _environment} =
               Ehos.EnvironmentLifecycle.create(operator, %{name: "staging", type: "production"})

      assert_received {:applied, "staging", :production}
    end

    test "is refused, changing nothing, when the API server refuses the object or cannot be reached",
         %{operator: operator} do
      # Asked before the write, and again after it timed out: the object is not there.
      mock_environment_status_not_found_n(2)
      mock_apply_environment_once({:error, :timeout})

      assert Ehos.EnvironmentLifecycle.create(operator, %{name: "staging", type: "production"}) ==
               {:error, :cluster_refused}

      assert Environments.get_environment_by_name("staging") == nil

      assert [%{outcome: :refused, reason: "cluster_refused", details: details}] =
               events("environment.create")

      assert details["cluster"] == "the Kubernetes API did not answer in time"

      mock_environment_status_once({:error, {:forbidden, "ehosenvironments is forbidden"}})

      assert Ehos.EnvironmentLifecycle.create(operator, %{name: "staging", type: "production"}) ==
               {:error, :cluster_refused}
    end

    test "that timed out is decided by whether the object was written", %{operator: operator} do
      # Before the write there is none; after it timed out, the API server had made it.
      mock_environment_status_after_write(%{
        type: "production",
        ready: :unknown,
        reason: nil,
        message: nil,
        clamped: nil,
        deleting: false,
        delivery: [],
        parked: %{
          count: 0,
          counts: nil,
          full: false,
          unseen: 0,
          messages: [],
          lost: [],
          requested: []
        }
      })

      mock_apply_environment_once({:error, :timeout})

      assert {:ok, _environment} =
               Ehos.EnvironmentLifecycle.create(operator, %{name: "staging", type: "production"})

      assert [%{outcome: :allowed}] = events("environment.create")
    end

    test "that timed out is refused when the object there is of another type", %{
      operator: operator
    } do
      # A production object left by a creation that did not commit: not what this one wrote.
      mock_environment_status_after_write(%{
        type: "ephemeral",
        ready: true,
        reason: nil,
        message: nil,
        clamped: nil,
        deleting: false,
        delivery: [],
        parked: %{
          count: 0,
          counts: nil,
          full: false,
          unseen: 0,
          messages: [],
          lost: [],
          requested: []
        }
      })

      mock_apply_environment_once({:error, :timeout})

      assert Ehos.EnvironmentLifecycle.create(operator, %{name: "staging", type: "production"}) ==
               {:error, :cluster_refused}
    end

    test "by the release command needs no signed-in person" do
      mock_environment_status_not_found_once()
      mock_apply_environment_reported_once()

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

      assert Ehos.EnvironmentLifecycle.create(c.operator, %{name: name, type: "production"}) ==
               {:error, :schema_too_long}

      assert Environments.get_environment_by_name(name) == nil

      assert [%{outcome: :refused, reason: "schema_too_long"} = event] =
               events("environment.create")

      assert event.details["too_long"] == ["ehos_#{c.application.name}_#{name}"]
      assert event.details["longest_name"] == 11
    end

    test "is allowed with a name one character shorter", c do
      mock_environment_status_not_found_once()
      mock_apply_environment_reported_once()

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

      mock_delete_environment_once("review-7")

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

    test "drops the requests about parked messages the cluster had not taken" do
      environment = environment_fixture(%{type: "production"})

      Repo.insert!(%Ehos.Deployments.ParkedRequest{
        id: Ecto.UUID.generate(),
        environment_id: environment.id,
        action: :drop,
        consumer: "office_sinvoices"
      })

      mock_delete_environment_once(environment.name)

      assert {:ok, _removed} =
               Ehos.EnvironmentLifecycle.remove(admin(), environment, environment.name)

      assert Repo.all(Ehos.Deployments.ParkedRequest) == []
      assert [%{details: details}] = events("environment.remove")
      assert details["deleted"] == %{"parked_requests" => 1}
    end

    test "frees its name once its object is gone", %{operator: operator} do
      environment = environment_fixture(%{name: "review-8"})
      mock_delete_environment(:ok)
      {:ok, _removed} = Ehos.EnvironmentLifecycle.remove(operator, environment, environment.name)

      mock_environment_status_not_found_once(["review-8"])
      mock_apply_environment_reported_once()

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

      assert Ehos.EnvironmentLifecycle.remove(remover, environment, environment.name) ==
               {:error, :in_use}

      assert Environments.get_environment(environment.id)

      assert [%{outcome: :refused, reason: "in_use", details: %{"named_by" => ["role_bindings"]}}] =
               events("environment.remove")
    end

    test "is refused while a version is in force there" do
      environment = environment_fixture(%{type: "production"})
      admin = admin()
      {:ok, _in_force} = put_in_force(admin, submit_manifest!(admin.person), environment)

      assert Ehos.EnvironmentLifecycle.remove(admin, environment, environment.name) ==
               {:error, :in_use}

      assert [%{details: %{"named_by" => ["versions_in_force"]}}] = events("environment.remove")
    end

    @tag evidence: "D-54"
    test "is refused while a resource binding names it" do
      environment = environment_fixture(%{type: "production"})
      default_binding_fixture(environment, resource_fixture(serves: :production))

      assert Ehos.EnvironmentLifecycle.remove(admin(), environment, environment.name) ==
               {:error, :in_use}

      assert [%{details: %{"named_by" => ["resource_bindings"]}}] = events("environment.remove")
    end

    test "is refused without ehos.environment.manage, and when already removed", %{
      operator: operator
    } do
      environment = environment_fixture()
      person = person_fixture()

      assert Ehos.EnvironmentLifecycle.remove(
               Scope.for_person(person),
               environment,
               environment.name
             ) == {:error, :forbidden}

      mock_delete_environment(:ok)
      {:ok, _removed} = Ehos.EnvironmentLifecycle.remove(operator, environment, environment.name)

      assert Ehos.EnvironmentLifecycle.remove(operator, environment, environment.name) ==
               {:error, :not_found}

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

      mock_delete_environment({:error, :timeout})
      mock_environment_status_found_deleting(going.name)

      assert {:ok, _removed} = Ehos.EnvironmentLifecycle.remove(operator, going, going.name)

      assert Ehos.EnvironmentLifecycle.remove(operator, staying, staying.name) ==
               {:error, :cluster_refused}

      refute Repo.get!(Environment, staying.id).removed_at
    end

    test "is refused, leaving the row, when the API server refuses the deletion", %{
      operator: operator
    } do
      environment = environment_fixture()

      mock_delete_environment_once(environment.name, {:error, {:forbidden, "cannot delete"}})

      assert Ehos.EnvironmentLifecycle.remove(operator, environment, environment.name) ==
               {:error, :cluster_refused}

      refute Repo.get!(Environment, environment.id).removed_at
    end

    test "leaves it out of every choice of scope, and refuses binding a role there", %{
      operator: operator
    } do
      environment = environment_fixture()
      mock_delete_environment(:ok)
      admin = admin()
      version = submit_manifest!(admin.person)
      {:ok, _removed} = Ehos.EnvironmentLifecycle.remove(operator, environment, environment.name)

      refute Enum.any?(Ehos.RoleBindings.scope_options(admin), fn {_label, scope} ->
               match?({:application, _, id} when id == environment.id, scope)
             end)

      assert Applications.put_version_in_force(admin, version, environment) ==
               {:error, :not_found}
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

  defp mock_environment_status_not_found_once(names \\ :any),
    do: mock_environment_status_not_found_n(1, names)

  defp mock_environment_status_not_found_n(count, names \\ :any) do
    expect(ClusterMock, :environment_status, count, fn name ->
      assert names == :any or name in names
      {:error, :not_found}
    end)
  end

  defp mock_environment_status_once(answer),
    do: expect(ClusterMock, :environment_status, fn _name -> answer end)

  defp mock_environment_status_once(name, answer),
    do: expect(ClusterMock, :environment_status, fn ^name -> answer end)

  # The first answer, before the write, is that there is none; every later one is `status`.
  defp mock_environment_status_after_write(status) do
    answers = :counters.new(1, [])

    stub(ClusterMock, :environment_status, fn _name ->
      :counters.add(answers, 1, 1)
      if :counters.get(answers, 1) == 1, do: {:error, :not_found}, else: {:ok, status}
    end)
  end

  # Every object is there; only `deleting`'s is being deleted.
  defp mock_environment_status_found_deleting(deleting) do
    stub(ClusterMock, :environment_status, fn name ->
      {:ok,
       %{
         type: "production",
         ready: true,
         reason: "Realised",
         message: nil,
         clamped: nil,
         deleting: name == deleting,
         delivery: [],
         parked: %{
           count: 0,
           counts: nil,
           full: false,
           unseen: 0,
           messages: [],
           lost: [],
           requested: []
         }
       }}
    end)
  end

  defp mock_apply_environment_once(answer),
    do: expect(ClusterMock, :apply_environment, fn _environment -> answer end)

  defp mock_apply_environment_reported_once do
    test = self()

    expect(ClusterMock, :apply_environment, fn environment ->
      send(test, {:applied, environment.name, environment.type})
      :ok
    end)
  end

  defp mock_delete_environment_once(name, answer \\ :ok),
    do: expect(ClusterMock, :delete_environment, fn ^name -> answer end)

  defp mock_delete_environment(answer),
    do: stub(ClusterMock, :delete_environment, fn _name -> answer end)
end
