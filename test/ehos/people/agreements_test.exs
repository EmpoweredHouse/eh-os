defmodule Ehos.People.AgreementsTest do
  # D-81: an application asks in its ehos.yaml/v3 to read the company's people; its workload becomes
  # a principal that can hold no role, and reads only once someone who holds ehos.people.manage at
  # the platform agrees, while its active deployment still asks. Each agreement and withdrawal is
  # recorded.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Authority.Principal
  alias Ehos.Deployments
  alias Ehos.Deployments.ClusterMock
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.Environment
  alias Ehos.People.{Agreement, Agreements}
  alias Ehos.Principals
  alias Ehos.RoleBindings
  alias Ehos.Workloads
  alias Ehos.Workloads.Workload

  @moduletag evidence: "D-81"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @later "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    # Someone who may deploy anywhere, and someone who may read the people: neither may agree.
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    reader = person_fixture()
    bind_role(reader, "ehos.people_reader")

    %{
      admin: Scope.for_person(administrator),
      operator: Scope.for_person(operator),
      reader: Scope.for_person(reader),
      target: target
    }
  end

  # An ehos.manifest/v3 of ledger, asking to read the people when `people?`.
  defp manifest(people?) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> Map.merge(%{"schema" => "ehos.manifest/v3", "ehos_yaml" => "ehos.yaml/v3"})
    |> then(&if(people?, do: put_in(&1, ["needs", "people"], "read"), else: &1))
    |> Jason.encode!()
  end

  defp deploy(c, people?, image \\ @image) do
    {:ok, deployment} = Deployments.deploy(c.admin, c.target, image, manifest(people?))
    deployment
  end

  defp ledger, do: Applications.get_application_by_name("ledger")

  # The operator's status for a deployment, available and running its digest: the poller makes it
  # active, and the one before it superseded.
  defp activate(deployment) do
    Deployments.reconcile(
      %{
        deployment.object => %{
          "metadata" => %{"name" => deployment.object, "generation" => 1},
          "spec" => deployment.spec,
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

  defp events(action),
    do: Repo.all(from e in Event, where: e.action == ^action, order_by: e.occurred_at)

  describe "the workload" do
    test "is made by the first deployment that asks, once, and labelled in the record", c do
      deploy(c, false)
      assert Workloads.get(ledger().id, c.target.id) == nil

      deploy(c, true)
      assert %Workload{id: id} = Workloads.get(ledger().id, c.target.id)
      assert %Principal{kind: :workload} = Repo.get!(Principal, id)

      deploy(c, true, @later)
      assert Repo.aggregate(Workload, :count) == 1

      assert Principals.labels([id]) == %{
               id => %{kind: :workload, label: "ledger in #{c.target.name}"}
             }
    end

    test "can be bound no role, platform or application", c do
      deploy(c, true)
      workload = Workloads.get(ledger().id, c.target.id)

      for {role, at} <- [
            {"ehos.people_reader", :platform},
            {"ehos.application_administrator", {:application, ledger().id, c.target.id}}
          ] do
        assert RoleBindings.bind(c.admin, workload.id, role, at) == {:error, :unknown_principal}
      end
    end
  end

  test "a deployment that asks is listed, agreed to by a people manager, and recorded", c do
    deploy(c, true)
    application = ledger()

    assert {:ok, [%{asks: true, agreement: nil, by: nil} = request]} =
             Agreements.requests(c.admin)

    assert {request.application.name, request.environment.id} == {"ledger", c.target.id}

    assert {:ok, %Agreement{} = agreement} =
             Agreements.agree(c.admin, application.id, c.target.id)

    assert agreement.agreed_by_id == c.admin.person.id

    assert {:ok, [%{asks: true, agreement: %Agreement{}, by: by}]} = Agreements.requests(c.admin)
    assert by == c.admin.person.email

    assert [event] = events("people.agree")
    assert {event.outcome, event.capability} == {:allowed, "ehos.people.manage"}
    assert {event.application_id, event.environment_id} == {application.id, c.target.id}
    assert event.subject_id == Workloads.get(application.id, c.target.id).id
    assert event.details["application"] == "ledger"
    assert event.details["environment"] == c.target.name

    # Agreed again: the same agreement, recorded again.
    assert {:ok, %Agreement{id: id}} = Agreements.agree(c.admin, application.id, c.target.id)
    assert id == agreement.id
    assert length(events("people.agree")) == 2
  end

  test "someone without ehos.people.manage at the platform is refused, and recorded", c do
    deploy(c, true)

    for scope <- [c.operator, c.reader, nil] do
      assert Agreements.requests(scope) == {:error, :forbidden}
      assert Agreements.agree(scope, ledger().id, c.target.id) == {:error, :forbidden}
    end

    assert Repo.aggregate(Agreement, :count) == 0
    assert [_, _, _] = events = events("people.agree")
    assert Enum.all?(events, &(&1.outcome == :refused and &1.reason == "forbidden"))
  end

  # #1689: the person reads their own refusals, so each names what they sent, the same whether an
  # application of that name exists or not.
  test "a refusal names the application by name, whether it is one or not", c do
    deploy(c, true)
    missing = "office-#{System.unique_integer([:positive])}"

    assert Agreements.agree(c.reader, ledger().id, c.target.id) == {:error, :forbidden}
    assert Agreements.agree(c.reader, missing, c.target.id) == {:error, :forbidden}

    assert [%{details: known}, %{details: unknown}] = events("people.agree")

    assert Map.take(known, ~w(application environment)) == %{
             "application" => "ledger",
             "environment" => c.target.name
           }

    assert Map.take(unknown, ~w(application environment)) == %{
             "application" => missing,
             "environment" => c.target.name
           }
  end

  test "only a request a deployment in force makes is agreed to", c do
    deploy(c, false)

    assert Agreements.agree(c.admin, ledger().id, c.target.id) ==
             {:error, :not_requested}

    assert Agreements.requests(c.admin) == {:ok, []}
    assert [%{outcome: :refused, reason: "not_requested"}] = events("people.agree")
  end

  test "ids that name nothing, and an environment removed, are not found", c do
    deploy(c, true)

    assert Agreements.agree(c.admin, "not an id", <<0, 255>>) == {:error, :not_found}

    # Sixteen raw bytes are an id to Ecto.UUID.cast/1, never to an event.
    {:ok, raw} = Ecto.UUID.dump(ledger().id)
    assert Agreements.agree(c.admin, raw, c.target.id) == {:error, :not_found}
    refute Agreements.reading?(raw, c.target.id)
    refute Agreements.reading?("not an id", nil)

    assert Agreements.agree(c.admin, Ecto.UUID.generate(), c.target.id) ==
             {:error, :not_found}

    assert Agreements.withdraw(c.admin, ledger().id, c.target.id) == {:error, :not_found}

    Repo.update_all(from(e in Environment, where: e.id == ^c.target.id),
      set: [removed_at: DateTime.utc_now()]
    )

    assert Agreements.agree(c.admin, ledger().id, c.target.id) == {:error, :not_found}
    assert Agreements.requests(c.admin) == {:ok, []}

    assert Enum.all?(events("people.agree"), &(&1.reason == "not_found"))
    assert [%{reason: "not_found"}] = events("people.withdraw")
  end

  describe "reading" do
    test "holds only while agreed and the active deployment asks", c do
      asking = deploy(c, true)
      application = ledger()
      refute Agreements.reading?(application.id, c.target.id)

      {:ok, _} = Agreements.agree(c.admin, application.id, c.target.id)
      # Agreed while the deployment is on its way: it reads once it is active.
      refute Agreements.reading?(application.id, c.target.id)

      activate(asking)
      assert Agreements.reading?(application.id, c.target.id)

      # A later deployment that no longer asks: asked while it rolls out, not once it is active.
      dropping = deploy(c, false, @later)
      assert Agreements.reading?(application.id, c.target.id)
      activate(dropping)
      refute Agreements.reading?(application.id, c.target.id)

      assert {:ok, [%{asks: false, agreement: %Agreement{}}]} = Agreements.requests(c.admin)
    end

    test "stops at the withdrawal, which is recorded", c do
      c |> deploy(true) |> activate()
      application = ledger()
      {:ok, _} = Agreements.agree(c.admin, application.id, c.target.id)
      assert Agreements.reading?(application.id, c.target.id)

      assert Agreements.withdraw(c.operator, application.id, c.target.id) ==
               {:error, :forbidden}

      assert {:ok, %Agreement{}} = Agreements.withdraw(c.admin, application.id, c.target.id)
      refute Agreements.reading?(application.id, c.target.id)

      assert [%{reason: "forbidden"}, %{outcome: :allowed}] = events("people.withdraw")
    end

    # D-161, rule 6: the row stays, marked, so a later deployment reads that it was withdrawn.
    @tag evidence: "D-161"
    test "a withdrawal keeps the agreement marked, unlisted and refused again, and agreeing gives it again",
         c do
      c |> deploy(true) |> activate()
      application = ledger()
      {:ok, given} = Agreements.agree(c.admin, application.id, c.target.id)
      {:ok, withdrawn} = Agreements.withdraw(c.admin, application.id, c.target.id)

      assert {withdrawn.id, Repo.get!(Agreement, given.id).withdrawn_at} ==
               {given.id, withdrawn.withdrawn_at}

      assert %DateTime{} = withdrawn.withdrawn_at
      assert {:ok, [%{asks: true, agreement: nil}]} = Agreements.requests(c.admin)

      assert Agreements.withdraw(c.admin, application.id, c.target.id) == {:error, :not_found}

      assert {:ok, %Agreement{id: id, withdrawn_at: nil, agreed_by_id: by}} =
               Agreements.agree(c.admin, application.id, c.target.id)

      assert {id, by} == {given.id, c.admin.person.id}
      assert Agreements.reading?(application.id, c.target.id)
    end

    # Its states are literal in Ehos.People.Agreements' queries, which name the table: held here to
    # the ones Ehos.Deployments.Deployment says are in force.
    test "a request is seen from each state a deployment is in force in, and from no other", c do
      deployment = deploy(c, true)

      for state <- Deployment.in_force() ++ [:failed, :superseded, :withdrawn] do
        Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id),
          set: [state: state]
        )

        assert {state, match?({:ok, [%{asks: true}]}, Agreements.requests(c.admin))} ==
                 {state, state in Deployment.in_force()}
      end
    end

    test "stops when the environment is removed, and is not inherited by its successor", c do
      c |> deploy(true) |> activate()
      application = ledger()
      {:ok, _} = Agreements.agree(c.admin, application.id, c.target.id)

      Repo.update_all(from(e in Environment, where: e.id == ^c.target.id),
        set: [removed_at: DateTime.utc_now()]
      )

      refute Agreements.reading?(application.id, c.target.id)

      successor = environment_fixture(%{name: c.target.name})
      refute Agreements.reading?(application.id, successor.id)
    end
  end

  describe "the application's environment tab" do
    test "shows the request to whoever may see the tab, and nothing where none is made", c do
      deploy(c, true)
      application = ledger()

      assert {:ok, %{asks: true, agreement: nil}} =
               Agreements.status(c.operator, application, c.target)

      {:ok, _} = Agreements.agree(c.admin, application.id, c.target.id)

      assert {:ok, %{asks: true, agreement: %Agreement{}}} =
               Agreements.status(c.operator, application, c.target)

      assert Agreements.status(c.reader, application, c.target) == {:error, :forbidden}

      elsewhere = environment_fixture()
      assert Agreements.status(c.admin, application, elsewhere) == {:ok, nil}
    end
  end
end
