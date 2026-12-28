defmodule Ehos.People.AgreementsTest do
  # D-81: an application asks in its ehos.yaml/v3 to read the company's people; its workload becomes
  # a principal that can hold no role, and reads only once someone who holds ehos.people.manage at
  # the platform agrees, while its active deployment still asks. Each agreement and withdrawal is
  # recorded. What it asks and what is agreed each have two parts (D-259): whose people it lists, and
  # whether it may check what they may do in it.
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
  alias Ehos.People.{Agreement, Agreements, Parts}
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

  # An ehos.manifest of ledger: a v11 that asks in parts when `people` is a mapping, and otherwise
  # a v3, asking to read the people when it is true.
  defp manifest(%{} = people) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> Map.merge(%{"schema" => "ehos.manifest/v11", "ehos_yaml" => "ehos.yaml/v9"})
    |> put_in(["needs", "people"], people)
    |> Jason.encode!()
  end

  defp manifest(people?) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> Map.merge(%{"schema" => "ehos.manifest/v3", "ehos_yaml" => "ehos.yaml/v3"})
    |> then(&if(people?, do: put_in(&1, ["needs", "people"], "read"), else: &1))
    |> Jason.encode!()
  end

  defp deploy(c, people, image \\ @image) do
    {:ok, deployment} = Deployments.deploy(c.admin, c.target, image, manifest(people))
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
    refute Agreements.holding(raw, c.target.id)
    refute Agreements.holding("not an id", nil)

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
      refute Agreements.holding(application.id, c.target.id)

      {:ok, _} = Agreements.agree(c.admin, application.id, c.target.id)
      # Agreed while the deployment is on its way: it reads once it is active.
      refute Agreements.holding(application.id, c.target.id)

      activate(asking)
      assert Agreements.holding(application.id, c.target.id)

      # A later deployment that no longer asks: asked while it rolls out, not once it is active.
      dropping = deploy(c, false, @later)
      assert Agreements.holding(application.id, c.target.id)
      activate(dropping)
      refute Agreements.holding(application.id, c.target.id)

      assert {:ok, [%{asks: false, agreement: %Agreement{}}]} = Agreements.requests(c.admin)
    end

    test "stops at the withdrawal, which is recorded", c do
      c |> deploy(true) |> activate()
      application = ledger()
      {:ok, _} = Agreements.agree(c.admin, application.id, c.target.id)
      assert Agreements.holding(application.id, c.target.id)

      assert Agreements.withdraw(c.operator, application.id, c.target.id) ==
               {:error, :forbidden}

      assert {:ok, %Agreement{}} = Agreements.withdraw(c.admin, application.id, c.target.id)
      refute Agreements.holding(application.id, c.target.id)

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
      assert Agreements.holding(application.id, c.target.id)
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

      refute Agreements.holding(application.id, c.target.id)

      successor = environment_fixture(%{name: c.target.name})
      refute Agreements.holding(application.id, successor.id)
    end
  end

  describe "the two parts of an agreement (D-259)" do
    @describetag evidence: "D-259"

    @application %{"list" => "application"}
    @application_check %{"list" => "application", "capabilities" => "check"}
    @company %{"list" => "company"}
    @company_check %{"list" => "company", "capabilities" => "check"}

    test "are given, lowered and raised again, each time by whoever names them, and recorded",
         c do
      c |> deploy(@company_check) |> activate()
      other = person_fixture()
      bind_role(other, "ehos.administrator")
      other = Scope.for_person(other)

      for {scope, named} <- [
            {c.admin, @company_check},
            {other, @company},
            {c.admin, @application_check},
            {other, @application},
            {c.admin, @company_check}
          ] do
        assert {:ok, agreement} = agree(scope, c, named)

        assert {parts(agreement), agreement.agreed_by_id} == {named, scope.person.id}
        assert holding(c) == named

        event = "people.agree" |> events() |> List.last()
        assert {event.outcome, event.actor_id} == {:allowed, scope.person.id}

        assert Map.take(event.details, ["list", "capabilities"]) ==
                 Map.merge(%{"capabilities" => nil}, named)
      end

      assert Repo.aggregate(Agreement, :count) == 1

      # A withdrawal is recorded with what it withdrew.
      {:ok, _} = Agreements.withdraw(c.admin, ledger().id, c.target.id)
      assert holding(c) == nil

      assert [%{details: %{"list" => "company", "capabilities" => "check"}}] =
               events("people.withdraw")
    end

    test "are refused when either is wider than asked, and the standing agreement stays", c do
      deploy(c, @application)
      {:ok, _} = agree(c.admin, c, @application)

      for named <- [@company, @application_check, @company_check] do
        assert agree(c.admin, c, named) == {:error, :wider_than_asked}
      end

      assert parts(Repo.one!(Agreement)) == @application

      assert [_allowed | refused] = events("people.agree")

      assert Enum.map(refused, &{&1.reason, Map.take(&1.details, ["list", "capabilities"])}) ==
               for(
                 named <- [@company, @application_check, @company_check],
                 do: {"wider_than_asked", Map.merge(%{"capabilities" => nil}, named)}
               )
    end

    test "with people: read asked, take the narrower list, and no check", c do
      c |> deploy(true) |> activate()

      assert agree(c.admin, c, @company_check) == {:error, :wider_than_asked}
      assert {:ok, _} = agree(c.admin, c, @company)
      assert holding(c) == @company

      assert {:ok, _} = agree(c.admin, c, @application)
      assert holding(c) == @application
    end

    test "that a deployment still rolling out asks are agreed, and hold once it is active", c do
      c |> deploy(@application) |> activate()
      wider = deploy(c, @company_check, @later)

      assert {:ok, [%{asked: asked}]} = Agreements.requests(c.admin)
      assert Parts.to_map(asked) == %{list: :company, capabilities: :check}

      assert {:ok, _} = agree(c.admin, c, @company_check)
      # What the active one asks bounds what holds.
      assert holding(c) == @application

      activate(wider)
      assert holding(c) == @company_check
    end

    test "hold each at the lower of what is agreed and what the active deployment asks", c do
      c |> deploy(@company_check) |> activate()

      for {agreed, asked, holds} <- [
            {@company_check, @application, @application},
            {@company, @application_check, @application},
            {@application_check, @company, @application},
            {@application, @company_check, @application},
            {@company_check, @company_check, @company_check}
          ] do
        deploy_only(c, @company_check)
        {:ok, _} = agree(c.admin, c, agreed)
        deploy_only(c, asked)

        assert {agreed, asked, holding(c)} == {agreed, asked, holds}
      end
    end

    test "are asked by the deployments in force together, each part by the widest", c do
      deploy(c, @company)
      deploy(c, @application_check, @later)

      assert {:ok, _} = agree(c.admin, c, @company_check)
    end

    test "are not asked by a spec whose peopleAccess is null, unlike one without the key", c do
      deployment = deploy(c, true)
      activate(deployment)
      assert {:ok, _} = agree(c.admin, c, @company)
      assert Agreements.reading(ledger().id, c.target.id) == {false, Parts.company()}

      spec = Map.put(deployment.spec, "peopleAccess", nil)
      Repo.update!(Ecto.Changeset.change(Repo.reload!(deployment), spec: spec))

      assert Agreements.reading(ledger().id, c.target.id) == {true, nil}
      assert Agreements.asked(ledger().id, c.target.id) == nil
    end

    test "are read by a deployment that asks in parts only with the list named, agreed or not",
         c do
      for {asked, names_list?} <- [
            {true, false},
            {@application, true},
            {@application_check, true},
            {@company, true},
            {@company_check, true}
          ] do
        deploy_only(c, asked)
        assert {asked, reading(c)} == {asked, {names_list?, nil}}

        {:ok, _} = agree(c.admin, c, if(asked == true, do: @company, else: asked))
        held = if asked == true, do: @company, else: asked
        assert {asked, reading(c)} == {asked, {names_list?, held}}

        {:ok, _} = Agreements.withdraw(c.admin, ledger().id, c.target.id)
      end
    end
  end

  # What an ehosctl older than the parts sends.
  describe "a request that names no part (D-259)" do
    @describetag evidence: "D-259"

    test "changes neither part of a standing agreement, nor whose it is, and is recorded", c do
      deploy(c, @company_check)
      {:ok, given} = agree(c.admin, c, @application_check)
      other = person_fixture()
      bind_role(other, "ehos.administrator")

      assert {:ok, same} = agree(Scope.for_person(other), c, %{})
      assert same == given

      assert %{outcome: :allowed, details: %{"list" => "application", "capabilities" => "check"}} =
               "people.agree" |> events() |> List.last()
    end

    test "agrees to the whole company with no check where a deployment asks people: read", c do
      deploy(c, true)
      deploy(c, @application_check, @later)

      assert {:ok, agreement} = agree(c.admin, c, %{})
      assert parts(agreement) == @company
    end

    test "is refused where none stands and deployments ask only in parts", c do
      for asked <- [@application, @company, @company_check] do
        deploy_only(c, asked)
        assert agree(c.admin, c, %{}) == {:error, :invalid}
      end

      assert Repo.aggregate(Agreement, :count) == 0
      assert Enum.all?(events("people.agree"), &(&1.reason == "invalid"))
    end

    test "after a withdrawal, takes nothing from the agreement withdrawn", c do
      deploy(c, true)
      {:ok, _} = agree(c.admin, c, @application)
      {:ok, _} = Agreements.withdraw(c.admin, ledger().id, c.target.id)

      assert {:ok, agreement} = agree(c.admin, c, %{})
      assert parts(agreement) == @company
    end
  end

  @tag evidence: "D-259"
  test "a request that names something else than the two parts is refused, and recorded", c do
    deploy(c, true)

    for named <- [
          %{"list" => "everyone"},
          %{"list" => nil},
          %{"list" => ["company"]},
          %{"capabilities" => "check"},
          %{"capabilities" => nil},
          %{"list" => "company", "capabilities" => "all"},
          %{"list" => "company", "capabilities" => true},
          %{"lists" => "application"},
          %{"list" => "company", "check" => true}
        ] do
      assert {named, agree(c.admin, c, named)} == {named, {:error, :invalid}}
    end

    assert Repo.aggregate(Agreement, :count) == 0
    assert Enum.all?(events("people.agree"), &(&1.reason == "invalid"))
  end

  defp agree(scope, c, named), do: Agreements.agree(scope, ledger().id, c.target.id, named)

  # The deployment the only one in force there, and active.
  defp deploy_only(c, people) do
    deployment = deploy(c, people)
    id = deployment.id
    Repo.update_all(from(d in Deployment, where: d.id != ^id), set: [state: :superseded])
    Repo.update_all(from(d in Deployment, where: d.id == ^id), set: [state: :active])
  end

  defp reading(c) do
    {names_list?, held} = Agreements.reading(ledger().id, c.target.id)
    {names_list?, held && named(held)}
  end

  defp holding(c),
    do: with(%Parts{} = held <- Agreements.holding(ledger().id, c.target.id), do: named(held))

  defp parts(%Agreement{} = agreement), do: agreement |> Parts.of() |> named()

  # The parts as a request names them.
  defp named(%Parts{} = parts) do
    for {key, value} <- Parts.to_map(parts),
        value != nil,
        into: %{},
        do: {Atom.to_string(key), Atom.to_string(value)}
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
