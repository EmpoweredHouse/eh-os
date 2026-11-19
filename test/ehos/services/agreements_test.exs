defmodule Ehos.Services.AgreementsTest do
  # D-175: a person who may deploy a utility service in an environment agrees that one application
  # there may call it, only while a deployment of the application in force there asks for it; the
  # service agreement holds while one still asks, until it is withdrawn. Each one given and
  # withdrawn is recorded, and the deployments' objects carry it without a new deployment.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.ClusterMock
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.Principals
  alias Ehos.Services.{Agreement, Agreements}

  @moduletag evidence: "D-175"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/acme/office@sha256:" <> String.duplicate("a", 64)
  @later "ghcr.io/acme/office@sha256:" <> String.duplicate("b", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    # An environment of no application, where both are deployed.
    target = environment_fixture()

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    service_name = "invoice-pdf-#{System.unique_integer([:positive])}"
    caller_name = "office-#{System.unique_integer([:positive])}"

    service = deploy(admin, target, service_manifest(service_name))
    caller = deploy(admin, target, caller_manifest(caller_name, [service_name]))

    %{
      admin: admin,
      target: target,
      service: Applications.get_application_by_name(service_name),
      caller: Applications.get_application_by_name(caller_name),
      service_deployment: service,
      caller_deployment: caller
    }
  end

  defp service_manifest(name) do
    Jason.encode!(%{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "kind" => "service",
      "application" => name,
      "serves" => [%{"name" => "http", "port" => 8080}],
      "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
    })
  end

  # An application of no database, asking for the utility services `services`.
  defp caller_manifest(name, services) do
    manifest =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> rename_manifest_v2(name)
      |> Map.merge(%{"schema" => "ehos.manifest/v9", "ehos_yaml" => "ehos.yaml/v8"})
      |> Map.put("needs", %{})

    manifest =
      if services == [],
        do: manifest,
        else: put_in(manifest, ["needs", "services"], Enum.map(services, &%{"name" => &1}))

    Jason.encode!(manifest)
  end

  defp deploy(scope, environment, manifest, image \\ @image) do
    {:ok, deployment} = Deployments.deploy(scope, environment, image, manifest)
    deployment
  end

  # The operator's status for a deployment, available and running its digest, with `spec` as its
  # object carries it: the poller makes it active, and the one before it superseded.
  defp reconciled(deployment, spec \\ nil) do
    Deployments.reconcile(
      %{
        deployment.object => %{
          "metadata" => %{"name" => deployment.object, "generation" => 1},
          "spec" => spec || deployment.spec,
          "status" => %{
            "deployment" => deployment.id,
            "image" => deployment.image_digest,
            "conditions" => [
              %{"type" => "Available", "status" => "True", "reason" => "Available"},
              %{"type" => "Progressing", "status" => "True", "reason" => "Done", "message" => "."}
            ]
          }
        }
      },
      pending_after: 30_000
    )
  end

  # A service whose decision after the one in force stalled while the caller's agreement held: it
  # is failed, and every write after it is told to the test.
  defp stalled_service(c) do
    test = self()
    _active = reconciled(c.service_deployment)
    {:ok, _agreement} = agree(c)
    stalled = deploy(c.admin, c.target, service_manifest(c.service.name), @later)
    object = stalled_object(stalled, Map.put(stalled.spec, "callers", [c.caller.name]), 3)
    assert [%{state: :failed}] = Deployments.reconcile(object, pending_after: 30_000)

    stub(ClusterMock, :apply_deployment, fn spec ->
      send(test, {:written, spec})
      :ok
    end)

    stalled
  end

  # The object carries `deployment`'s spec, as the poller reads it back under the lock.
  defp mock_carried(deployment),
    do: stub(ClusterMock, :deployment_spec, fn _name -> {:ok, deployment.spec} end)

  # D-67, D-185: the object of `stalled`, carrying `spec` at `generation`, as the operator leaves it
  # once it recorded the decision stalled, at `opts[:stalled]`'s generation or this one.
  defp stalled_object(stalled, spec, generation, opts \\ []) do
    %{
      stalled.object => %{
        "metadata" => %{"name" => stalled.object, "generation" => generation},
        "spec" => spec,
        "status" => %{
          "deployment" => stalled.id,
          "stalled" => Keyword.get(opts, :stalled, generation),
          "stalledDeployment" => stalled.id,
          "conditions" => [
            %{"type" => "Available", "status" => "True", "reason" => "Restored"},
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

  defp agree(c, scope \\ nil),
    do: Agreements.agree(scope || c.admin, c.service.id, c.caller.id, c.target.id)

  defp withdraw(c, scope \\ nil),
    do: Agreements.withdraw(scope || c.admin, c.service.id, c.caller.id, c.target.id)

  defp events(action),
    do:
      Repo.all(
        from e in Event,
          where: e.action == ^action,
          order_by: e.occurred_at,
          select: {e.outcome, e.reason}
      )

  defp holding(c),
    do: Enum.filter(Agreements.holding(), &(&1.environment_id == c.target.id))

  describe "a service agreement given" do
    test "by a person who may deploy the service there holds, with the service's address", c do
      assert {:ok, %Agreement{withdrawn_at: nil} = agreement} = agree(c)
      assert agreement.agreed_by_id == c.admin.person.id

      assert holding(c) == [
               %{
                 service_id: c.service.id,
                 service: c.service.name,
                 application_id: c.caller.id,
                 application: c.caller.name,
                 environment_id: c.target.id,
                 address: %{entry: "http", port: 8080}
               }
             ]

      assert events("service.agree") == [{:allowed, nil}]
    end

    test "again changes nothing, and is recorded", c do
      {:ok, first} = agree(c)
      assert {:ok, again} = agree(c)
      assert again.id == first.id
      assert again.inserted_at == first.inserted_at
      assert events("service.agree") == [{:allowed, nil}, {:allowed, nil}]
    end

    test "is shown on both sides' environment tabs", c do
      {:ok, agreement} = agree(c)

      assert {:ok, [from_service]} = Agreements.requests(c.admin, c.service, c.target)
      assert {:ok, [from_caller]} = Agreements.requests(c.admin, c.caller, c.target)
      assert from_service == from_caller

      assert %{
               service: service,
               application: caller,
               asks: true,
               deployed: true,
               holds: true,
               agreement: ^agreement
             } = from_service

      assert {service, caller} == {c.service.name, c.caller.name}
    end

    test "is asked for before it is given, and the service's tab lists the application", c do
      assert {:ok, [request]} = Agreements.requests(c.admin, c.service, c.target)

      assert %{application: caller, asks: true, agreement: nil, holds: false, deployed: true} =
               request

      assert caller == c.caller.name
    end
  end

  describe "a service agreement is refused, and recorded," do
    test "to a person who may not deploy the service there", c do
      developer = person_fixture()
      bind_role(developer, "ehos.application_administrator", {:application, c.caller.id})

      assert agree(c, Scope.for_person(developer)) == {:error, :forbidden}
      assert agree(c, Scope.for_person(person_fixture())) == {:error, :forbidden}

      assert events("service.agree") == [{:refused, "forbidden"}, {:refused, "forbidden"}]
      assert holding(c) == []
    end

    # #1689: the person reads their own refusals, so each names what they sent, the same whether
    # an application of that name exists or not.
    test "naming the applications by name, whether each is one or not", c do
      stranger = Scope.for_person(person_fixture())
      missing = "office-#{System.unique_integer([:positive])}"

      assert agree(c, stranger) == {:error, :forbidden}

      assert Agreements.agree(stranger, c.service.id, missing, c.target.id) ==
               {:error, :forbidden}

      named =
        Repo.all(
          from e in Event,
            where: e.action == "service.agree",
            order_by: e.occurred_at,
            select: e.details
        )

      assert named == [
               %{
                 "service" => c.service.name,
                 "application" => c.caller.name,
                 "environment" => c.target.name
               },
               %{
                 "service" => c.service.name,
                 "application" => missing,
                 "environment" => c.target.name
               }
             ]
    end

    # #1689: a refusal of the application's side is placed in the application when one of that
    # name exists, so the person's own record names neither where they may not open it.
    test "the application's side, read back the same by the person whether the application is one or not",
         c do
      stranger = Scope.for_person(person_fixture())
      missing = "office-#{System.unique_integer([:positive])}"

      for application <- [c.caller.id, missing] do
        assert Agreements.agree_for_application(
                 stranger,
                 c.service.id,
                 application,
                 c.target.id,
                 []
               ) ==
                 {:error, :forbidden}
      end

      assert [newer, older] =
               for(
                 %{event: event} <- Principals.list_own_events(stranger),
                 do:
                   Map.take(event, [
                     :application_id,
                     :environment_id,
                     :application,
                     :environment,
                     :details
                   ])
               )

      assert %{application_id: nil, environment_id: nil} = older
      assert Map.delete(older, :details) == Map.delete(newer, :details)
      assert older.details["application"] == c.caller.name
      assert newer.details["application"] == missing
    end

    test "for an application that does not ask for the service", c do
      other = "office-#{System.unique_integer([:positive])}"
      deploy(c.admin, c.target, caller_manifest(other, []))
      other = Applications.get_application_by_name(other)

      assert Agreements.agree(c.admin, c.service.id, other.id, c.target.id) ==
               {:error, :not_requested}

      assert events("service.agree") == [{:refused, "not_requested"}]
    end

    test "when the service is not a utility service, and as not asked when the caller is one",
         c do
      assert Agreements.agree(c.admin, c.caller.id, c.caller.id, c.target.id) ==
               {:error, :not_found}

      assert Agreements.agree(c.admin, c.service.id, c.service.id, c.target.id) ==
               {:error, :not_requested}

      assert Agreements.agree(c.admin, c.caller.id, c.service.id, c.target.id) ==
               {:error, :not_found}

      # The same request the wrong way round on the application's side: the first row is no
      # utility service, so it is refused before the second row is taken.
      assert Agreements.agree_for_application(c.admin, c.caller.id, c.service.id, c.target.id, []) ==
               {:error, :not_found}
    end

    test "past the most callers one utility service has in one environment", c do
      now = DateTime.utc_now(:second)
      run = System.unique_integer([:positive])

      {_count, others} =
        Repo.insert_all(
          Ehos.Applications.Application,
          for(
            n <- 1..Ehos.Cluster.max_callers(),
            do: %{name: "caller-#{run}-#{n}", inserted_at: now}
          ),
          returning: [:id]
        )

      Repo.insert_all(
        Agreement,
        for other <- others do
          %{
            service_id: c.service.id,
            application_id: other.id,
            environment_id: c.target.id,
            agreed_by_id: c.admin.person.id,
            inserted_at: DateTime.utc_now()
          }
        end
      )

      assert agree(c) == {:error, :too_many_callers}
      assert events("service.agree") == [{:refused, "too_many_callers"}]

      # The caller among the 128 asks again: given again, as it already holds.
      Repo.update_all(from(g in Agreement, where: g.application_id == ^hd(others).id),
        set: [application_id: c.caller.id]
      )

      assert {:ok, %Agreement{}} = agree(c)

      Repo.update_all(from(g in Agreement, where: g.application_id == ^hd(others).id),
        set: [withdrawn_at: DateTime.utc_now()]
      )

      assert {:ok, %Agreement{}} = agree(c)
    end

    test "in an ephemeral environment of one of the two", c do
      owned = environment_fixture()

      {:ok, template} =
        Templates.create(c.admin, %{"name" => "try-#{System.unique_integer([:positive])}"})

      expires_at = DateTime.add(DateTime.utc_now(:second), 3600)

      Repo.update_all(from(e in Environment, where: e.id == ^owned.id),
        set: [application_id: c.caller.id, template_id: template.id, expires_at: expires_at]
      )

      assert Agreements.agree(c.admin, c.service.id, c.caller.id, owned.id) ==
               {:error, :not_found}
    end

    test "in an environment that was removed, or with ids that are none", c do
      Repo.update_all(from(e in Environment, where: e.id == ^c.target.id),
        set: [removed_at: DateTime.utc_now(:second)]
      )

      assert agree(c) == {:error, :not_found}
      assert Agreements.agree(c.admin, "x", c.caller.id, c.target.id) == {:error, :not_found}

      assert [{:refused, "not_found"}, {:refused, "not_found"}] = events("service.agree")
    end
  end

  describe "a caller that is none" do
    test "is refused as one that does not ask, to a person who may deploy the service there", c do
      deployer = person_fixture()

      bind_role(
        deployer,
        "ehos.application_administrator",
        {:application, c.service.id, c.target.id}
      )

      scope = Scope.for_person(deployer)

      # #1612: an application that exists and does not ask is refused the same way, so the
      # refusal does not tell whether an application of that name exists.
      other = "office-#{System.unique_integer([:positive])}"
      deploy(c.admin, c.target, caller_manifest(other, []))
      other = Applications.get_application_by_name(other)

      assert Agreements.agree(scope, c.service.id, "office-typo", c.target.id) ==
               {:error, :not_requested}

      assert Agreements.agree(scope, c.service.id, Ecto.UUID.generate(), c.target.id) ==
               {:error, :not_requested}

      assert Agreements.agree(scope, c.service.id, other.id, c.target.id) ==
               {:error, :not_requested}

      # A withdrawal is refused the same way for a caller that is none and one with no agreement.
      assert Agreements.withdraw(scope, c.service.id, Ecto.UUID.generate(), c.target.id) ==
               {:error, :not_found}

      assert Agreements.withdraw(scope, c.service.id, other.id, c.target.id) ==
               {:error, :not_found}

      assert events("service.agree") == [
               {:refused, "not_requested"},
               {:refused, "not_requested"},
               {:refused, "not_requested"}
             ]
    end

    test "is not found in an ephemeral environment, as an application that exists is", c do
      owned = environment_fixture()

      {:ok, template} =
        Templates.create(c.admin, %{"name" => "try-#{System.unique_integer([:positive])}"})

      Repo.update_all(from(e in Environment, where: e.id == ^owned.id),
        set: [
          application_id: c.service.id,
          template_id: template.id,
          expires_at: DateTime.add(DateTime.utc_now(:second), 3600)
        ]
      )

      assert Agreements.agree(c.admin, c.service.id, c.caller.id, owned.id) ==
               {:error, :not_found}

      assert Agreements.agree(c.admin, c.service.id, Ecto.UUID.generate(), owned.id) ==
               {:error, :not_found}

      assert Agreements.agree(c.admin, c.service.id, "office-typo", owned.id) ==
               {:error, :not_found}
    end
  end

  describe "a service agreement withdrawn" do
    test "no longer holds, and is kept marked withdrawn", c do
      {:ok, _agreement} = agree(c)
      assert {:ok, %Agreement{withdrawn_at: %DateTime{}}} = withdraw(c)

      assert holding(c) == []

      assert {:ok, [%{agreement: nil, asks: true}]} =
               Agreements.requests(c.admin, c.service, c.target)

      assert Repo.aggregate(Agreement, :count) >= 1
    end

    test "again, or never given, is refused as not found", c do
      assert withdraw(c) == {:error, :not_found}
      {:ok, _agreement} = agree(c)
      {:ok, _withdrawn} = withdraw(c)
      assert withdraw(c) == {:error, :not_found}

      assert events("service.withdraw") == [
               {:refused, "not_found"},
               {:allowed, nil},
               {:refused, "not_found"}
             ]
    end

    test "is given again by the next person who agrees", c do
      {:ok, first} = agree(c)
      {:ok, _withdrawn} = withdraw(c)

      owner = person_fixture()
      bind_role(owner, "ehos.platform_operator")
      assert {:ok, again} = agree(c, Scope.for_person(owner))

      assert again.id == first.id
      assert again.withdrawn_at == nil
      assert again.agreed_by_id == owner.id
      assert [_held] = holding(c)
    end

    test "by a person who may not deploy the service there is refused", c do
      {:ok, _agreement} = agree(c)
      assert withdraw(c, Scope.for_person(person_fixture())) == {:error, :forbidden}
      assert [_held] = holding(c)
    end
  end

  # #1614: a utility service is not taken from under its callers. Its newest deployment gives them
  # their address, so one that serves nothing is refused while a service agreement names it; an
  # ephemeral environment taken down whole withdraws its callers with it.
  describe "a utility service with callers" do
    test "is refused a deployment that serves nothing, naming them, until they are withdrawn",
         c do
      {:ok, _agreement} = agree(c)

      serving_nothing =
        c.service.name |> service_manifest() |> Jason.decode!() |> Map.delete("serves")

      assert {:error, [reason]} =
               Deployments.deploy(c.admin, c.target, @later, Jason.encode!(serving_nothing))

      assert reason ==
               "serves: the utility service #{c.service.name} would serve nothing in " <>
                 "#{c.target.name}, where #{c.caller.name} have a service agreement for it. " <>
                 "Withdraw those service agreements first, or keep an entry in serves"

      assert [%{application_id: caller_id}] = holding(c)
      assert caller_id == c.caller.id

      {:ok, _withdrawn} = withdraw(c)

      assert {:ok, _deployment} =
               Deployments.deploy(c.admin, c.target, @later, Jason.encode!(serving_nothing))
    end

    test "is withdrawn with them when their environment is taken down", c do
      {:ok, _agreement} = agree(c)

      stub(Ehos.Environments.ClusterMock, :delete_environment, fn _name -> :ok end)
      stub(ClusterMock, :deployment_objects, fn -> {:ok, %{}} end)

      assert {:ok, _removed} = Ehos.EnvironmentLifecycle.remove(c.admin, c.target, c.target.name)

      assert Repo.get!(Deployments.Deployment, c.service_deployment.id).state == :withdrawn
      assert Repo.get!(Deployments.Deployment, c.caller_deployment.id).state == :withdrawn
      assert holding(c) == []
    end
  end

  describe "a service agreement holds only" do
    test "while a deployment of the application in force there asks for the service", c do
      {:ok, _agreement} = agree(c)
      reconciled(c.caller_deployment)

      later = deploy(c.admin, c.target, caller_manifest(c.caller.name, []), @later)
      # The deployment that asks is still in force while the later one rolls out.
      assert [_held] = holding(c)

      reconciled(later)
      assert holding(c) == []

      assert {:ok, [%{asks: false, holds: false, agreement: %Agreement{}}]} =
               Agreements.requests(c.admin, c.service, c.target)
    end

    # The address the service's object carries, whose Service and callers' rule the operator
    # writes from the same spec.
    test "with the address its newest deployment serves, as its object does", c do
      {:ok, _agreement} = agree(c)
      reconciled(c.service_deployment)

      moved =
        c.service.name
        |> service_manifest()
        |> Jason.decode!()
        |> Map.put("serves", [%{"name" => "api", "port" => 9090}])
        |> Jason.encode!()

      deploy(c.admin, c.target, moved, @later)

      assert [%{address: %{entry: "api", port: 9090}}] = holding(c)
    end

    test "with no address while the service has no deployment in force there", c do
      {:ok, _agreement} = agree(c)

      Repo.update_all(
        from(d in Ehos.Deployments.Deployment, where: d.id == ^c.service_deployment.id),
        set: [state: :failed]
      )

      assert [%{address: nil}] = holding(c)
    end
  end

  # The deployments' objects carry what holds, written again by the poller: neither side is
  # deployed again.
  describe "the cluster" do
    test "is told of a service agreement given and withdrawn, on the poller's next pass", c do
      test = self()
      service = reconciled(c.service_deployment) |> Enum.find(&(&1.id == c.service_deployment.id))
      caller = reconciled(c.caller_deployment) |> Enum.find(&(&1.id == c.caller_deployment.id))

      expect(ClusterMock, :apply_deployment, 2, fn spec ->
        send(test, {:written, spec})
        :ok
      end)

      {:ok, _agreement} = agree(c)
      reconciled(service)
      reconciled(caller)

      assert_received {:written, %{"kind" => "service", "callers" => [callers]}}
      assert callers == c.caller.name

      assert_received {:written, %{"calls" => [call], "services" => [asked]}}
      assert call == %{"service" => c.service.name, "entry" => "http", "port" => 8080}
      assert asked == c.service.name

      expect(ClusterMock, :apply_deployment, fn spec ->
        send(test, {:written, spec})
        :ok
      end)

      {:ok, _withdrawn} = withdraw(c)
      with_callers = Map.put(service.spec, "callers", [c.caller.name])
      reconciled(service, with_callers)

      assert_received {:written, %{"kind" => "service"} = written}
      refute Map.has_key?(written, "callers")
    end

    # D-185 (#1611): a withdrawal reaches a utility service whose rollout stalled, through the
    # stalled decision written again, which the operator keeps stalled; never through the one in
    # force before it, which would undo what the operator put back.
    @tag evidence: "D-185"
    test "is told of a service agreement withdrawn while the service's rollout is stalled", c do
      stalled = stalled_service(c)
      object = stalled_object(stalled, Map.put(stalled.spec, "callers", [c.caller.name]), 3)
      mock_carried(stalled)

      {:ok, _withdrawn} = withdraw(c)
      assert Deployments.reconcile(object, pending_after: 30_000) == []

      assert_received {:written, %{"kind" => "service"} = written}
      assert written["deployment"] == stalled.id
      refute Map.has_key?(written, "callers")

      # Written again, and not yet seen by the operator: neither written over nor again.
      object = stalled_object(stalled, stalled.spec, 4, stalled: 3)
      assert Deployments.reconcile(object, pending_after: 30_000) == []
      refute_received {:written, _spec}
    end

    # A later decision whose write the cluster refused leaves the stalled one on the object.
    @tag evidence: "D-185"
    test "is told through a stalled decision that a later failed decision left there", c do
      stalled = stalled_service(c)
      object = stalled_object(stalled, Map.put(stalled.spec, "callers", [c.caller.name]), 3)

      test = self()

      ClusterMock
      |> stub(:apply_deployment, fn
        %{"image" => @image} ->
          {:error, :timeout}

        spec ->
          send(test, {:written, spec})
          :ok
      end)
      |> expect(:deployment_spec, fn _name -> {:error, :not_found} end)

      {:error, {:cluster_refused, _later}} =
        Deployments.deploy(c.admin, c.target, @image, service_manifest(c.service.name))

      mock_carried(stalled)
      {:ok, _withdrawn} = withdraw(c)
      assert Deployments.reconcile(object, pending_after: 30_000) == []

      assert_received {:written, written}
      assert written["deployment"] == stalled.id
      refute Map.has_key?(written, "callers")
    end

    @tag evidence: "D-185"
    test "is not told through a stalled decision another write has replaced since", c do
      stalled = stalled_service(c)
      object = stalled_object(stalled, Map.put(stalled.spec, "callers", [c.caller.name]), 3)
      {:ok, _withdrawn} = withdraw(c)

      stub(ClusterMock, :deployment_spec, fn _name ->
        {:ok, %{"deployment" => Ecto.UUID.generate()}}
      end)

      assert Deployments.reconcile(object, pending_after: 30_000) == []
      refute_received {:written, _spec}
    end

    @tag evidence: "D-185"
    test "is said not to reach a stalled service while its object cannot be read", c do
      stalled = stalled_service(c)
      object = stalled_object(stalled, Map.put(stalled.spec, "callers", [c.caller.name]), 3)
      {:ok, _withdrawn} = withdraw(c)
      stub(ClusterMock, :deployment_spec, fn _name -> {:error, :timeout} end)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert Deployments.reconcile(object, pending_after: 30_000) == []
        end)

      refute_received {:written, _spec}
      assert log =~ "does not carry #{stalled.id}'s spec"
    end

    # The operator names the stalled decision on its next pass; until then a write would move the
    # generation past the only mark it has, and it would roll the stalled decision out again.
    @tag evidence: "D-185"
    test "is not told through a stall recorded before the operator named its decision", c do
      stalled = stalled_service(c)
      spec = Map.put(stalled.spec, "callers", [c.caller.name])
      mock_carried(stalled)
      {:ok, _withdrawn} = withdraw(c)

      object =
        update_in(
          stalled_object(stalled, spec, 3),
          [stalled.object, "status"],
          &Map.delete(&1, "stalledDeployment")
        )

      assert Deployments.reconcile(object, pending_after: 30_000) == []
      refute_received {:written, _spec}
    end

    # The stalled decision's write timed out and landed after a later one's: the later one, in
    # force, is written again over it, as its writer meant.
    @tag evidence: "D-185"
    test "is told through the decision in force when a stalled one landed over it late", c do
      stalled = stalled_service(c)
      later = deploy(c.admin, c.target, service_manifest(c.service.name), @image)
      assert_received {:written, %{"deployment" => later_id}}
      assert later_id == later.id

      object = stalled_object(stalled, Map.put(stalled.spec, "callers", [c.caller.name]), 4)
      {:ok, _withdrawn} = withdraw(c)
      assert Deployments.reconcile(object, pending_after: 30_000) == []

      assert_received {:written, written}
      assert written["deployment"] == later.id
      refute Map.has_key?(written, "callers")
    end

    test "is not written again while its objects carry what holds", c do
      service = reconciled(c.service_deployment) |> Enum.find(&(&1.id == c.service_deployment.id))
      {:ok, _agreement} = agree(c)

      test = self()

      stub(ClusterMock, :apply_deployment, fn spec ->
        send(test, {:written, spec})
        :ok
      end)

      reconciled(service, Map.put(service.spec, "callers", [c.caller.name]))
      refute_received {:written, _spec}
    end
  end
end
