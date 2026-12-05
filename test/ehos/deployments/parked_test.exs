defmodule Ehos.Deployments.ParkedTest do
  # D-216: a person asks the operator to deliver again, or drop, what a subscriber did not take.
  use Ehos.DataCase, async: true, group: :office_application

  import Ecto.Query
  import ExUnit.CaptureLog
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.ParkedRequest
  alias Ehos.Environments.{Cluster, ClusterMock}

  @moduletag evidence: "D-216"

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)
    staging = environment_fixture()
    production = environment_fixture()

    deployer = person_fixture()

    bind_role(
      deployer,
      "ehos.application_administrator",
      {:application, application.id, staging.id}
    )

    %{
      application: application,
      staging: staging,
      production: production,
      deployer: Scope.for_person(deployer),
      nobody: Scope.for_person(person_fixture())
    }
  end

  # The operator's report: a message of `application`'s consumer parked, and another's.
  defp reported(application) do
    parked = fn consumer, name ->
      %{
        "sequence" => 3,
        "consumer" => consumer,
        "application" => name,
        "event" => "billing.invoice_issued.v1",
        "engineConsumer" => "#{name}.ledger:inbox:invoices",
        "id" => "event-5",
        "parkedAt" => "2026-12-04T10:00:00Z",
        "deliveries" => 10
      }
    end

    Cluster.status(%{
      "status" => %{
        "eventsDelivery" => [
          %{
            "consumer" => "ours",
            "application" => application.name,
            "event" => "billing.invoice_issued.v1",
            "engineConsumer" => "#{application.name}.ledger:inbox:invoices"
          }
        ],
        "eventsParked" => %{
          "count" => 2,
          "messages" => [parked.("ours", application.name), parked.("theirs", "payroll")]
        }
      }
    })
  end

  defp recorded(action),
    do:
      Repo.all(
        from e in Event,
          where: e.action == ^action,
          select: %{outcome: e.outcome, reason: e.reason, details: e.details}
      )

  test "asks the operator to deliver a parked message again, and records it", c do
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)
    test = self()

    # #2129: the decision has committed, its record with it, before the request reaches the
    # cluster.
    expect(ClusterMock, :request_parked, fn name, request ->
      send(test, {:requested, name, request, Repo.in_transaction?()})
      :ok
    end)

    attrs = %{"action" => "deliver", "consumer" => "ours", "sequence" => 3}
    assert {:ok, request} = Deployments.request_parked(c.deployer, c.staging, attrs)

    # #2130: the request names the copy listed at that sequence.
    assert request == %{
             id: request.id,
             action: :deliver,
             consumer: "ours",
             sequence: 3,
             parked_id: "event-5",
             parked_at: ~U[2026-12-04 10:00:00Z]
           }

    staging = c.staging.name
    assert_received {:requested, ^staging, ^request, false}

    id = request.id

    assert [%{outcome: :allowed, details: %{"application" => name, "request" => ^id}}] =
             recorded("parked_message.deliver")

    assert name == c.application.name
    # Taken by the cluster: nothing is left to write again.
    assert Repo.all(ParkedRequest) == []
  end

  test "refuses a sequence the operator did not list of that consumer", c do
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)

    attrs = %{"action" => "drop", "consumer" => "ours", "sequence" => 4}
    assert Deployments.request_parked(c.deployer, c.staging, attrs) == {:error, :not_found}
    assert Repo.all(ParkedRequest) == []
  end

  test "keeps a decided request the cluster did not take, and writes it on a later pass", c do
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)
    expect(ClusterMock, :request_parked, fn _name, _request -> {:error, :timeout} end)
    attrs = %{"action" => "drop", "consumer" => "ours"}

    log =
      capture_log(fn ->
        assert {:ok, request} = Deployments.request_parked(c.deployer, c.staging, attrs)
        send(self(), {:request, request})
      end)

    assert_received {:request, request}
    assert log =~ "The request #{request.id} about parked messages in #{c.staging.name} is on"
    assert [%{outcome: :allowed}] = recorded("parked_message.drop")
    assert [%ParkedRequest{id: id}] = Repo.all(ParkedRequest)
    assert id == request.id

    staging = c.staging.name
    expect(ClusterMock, :request_parked, fn ^staging, ^request -> :ok end)
    assert Deployments.write_parked_requests() == 1
    assert Repo.all(ParkedRequest) == []
  end

  test "drops a request whose environment's object is gone, and keeps one the cluster refuses",
       c do
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)
    stub(ClusterMock, :request_parked, fn _name, _request -> {:error, :timeout} end)
    attrs = %{"action" => "drop", "consumer" => "ours"}

    capture_log(fn ->
      assert {:ok, gone} = Deployments.request_parked(c.deployer, c.staging, attrs)
      assert {:ok, _kept} = Deployments.request_parked(c.deployer, c.staging, attrs)
      send(self(), {:gone, gone.id})
    end)

    assert_received {:gone, gone}

    stub(ClusterMock, :request_parked, fn
      _name, %{id: ^gone} -> {:error, :not_found}
      _name, _request -> {:error, :conflict}
    end)

    log = capture_log(fn -> assert Deployments.write_parked_requests() == 1 end)
    assert log =~ "The request #{gone} about parked messages in #{c.staging.name} is dropped"
    assert [%ParkedRequest{id: kept}] = Repo.all(ParkedRequest)
    assert kept != gone
  end

  test "drops every parked message of a consumer", c do
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)
    expect(ClusterMock, :request_parked, fn _name, %{action: :drop, sequence: nil} -> :ok end)

    assert {:ok, %{action: :drop}} =
             Deployments.request_parked(c.deployer, c.staging, %{
               "action" => "drop",
               "consumer" => "ours"
             })
  end

  test "refuses a consumer of an application the person may not deploy there", c do
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)
    attrs = %{"action" => "drop", "consumer" => "theirs"}

    # payroll is no application of this installation.
    assert Deployments.request_parked(c.deployer, c.staging, attrs) == {:error, :not_found}

    # Its own application, in an environment where it may not deploy.
    attrs = %{"action" => "drop", "consumer" => "ours"}
    assert Deployments.request_parked(c.deployer, c.production, attrs) == {:error, :forbidden}

    assert [%{outcome: :refused, reason: "not_found"}, %{outcome: :refused, reason: "forbidden"}] =
             recorded("parked_message.drop")
  end

  test "refuses whoever deploys nothing in the environment before it reads the cluster", c do
    attrs = %{"action" => "deliver", "consumer" => "ours"}
    assert Deployments.request_parked(c.nobody, c.staging, attrs) == {:error, :forbidden}

    # The deployer of staging learns nothing of production's consumers, known or not.
    for consumer <- ["ours", "unknown"] do
      attrs = %{"action" => "drop", "consumer" => consumer}
      assert Deployments.request_parked(c.deployer, c.production, attrs) == {:error, :forbidden}
    end
  end

  test "refuses to deliver again to a consumer no grant names any more, and drops for it", c do
    # The operator reports no delivery of `ours`: no grant names it any more.
    status = update_in(reported(c.application), [:delivery], fn _delivery -> [] end)
    stub(ClusterMock, :environment_status, fn _name -> {:ok, status} end)
    expect(ClusterMock, :request_parked, fn _name, %{action: :drop} -> :ok end)

    attrs = %{"action" => "deliver", "consumer" => "ours", "sequence" => 3}
    assert Deployments.request_parked(c.deployer, c.staging, attrs) == {:error, :not_in_force}

    attrs = %{"action" => "drop", "consumer" => "ours", "sequence" => 3}
    assert {:ok, %{action: :drop}} = Deployments.request_parked(c.deployer, c.staging, attrs)
  end

  test "refuses the deployer of one application the consumer of another in the environment", c do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    payroll = manifest_fixture() |> Jason.encode!() |> String.replace("office", "payroll")
    submit_manifest!(administrator, Jason.decode!(payroll))
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)

    attrs = %{"action" => "drop", "consumer" => "theirs"}
    assert Deployments.request_parked(c.deployer, c.staging, attrs) == {:error, :forbidden}

    assert [%{outcome: :refused, details: %{"needs" => "ehos.application.deploy"}}] =
             recorded("parked_message.drop")
  end

  test "says when the cluster does not hold the environment, or does not answer", c do
    attrs = %{"action" => "drop", "consumer" => "ours"}

    expect(ClusterMock, :environment_status, fn _name -> {:error, :not_found} end)
    assert Deployments.request_parked(c.deployer, c.staging, attrs) == {:error, :not_found}

    expect(ClusterMock, :environment_status, fn _name -> {:error, :timeout} end)
    assert Deployments.request_parked(c.deployer, c.staging, attrs) == {:error, :cluster_refused}
    assert Repo.all(ParkedRequest) == []
  end

  test "refuses a request that is not one", c do
    for attrs <- [
          %{"action" => "resend", "consumer" => "ours"},
          %{"action" => "drop"},
          %{"action" => "drop", "consumer" => "ours", "sequence" => 0},
          %{"action" => "drop", "consumer" => "ours", "sequence" => "3"}
        ] do
      assert Deployments.request_parked(c.deployer, c.staging, attrs) == {:error, :invalid}
    end
  end

  test "shows the parked messages of the applications a person may see", c do
    shown = Deployments.parked(reported(c.application), MapSet.new([c.application.name]))

    assert %{count: 2, messages: [%{consumer: "ours"}]} = shown
  end
end
