defmodule Ehos.Deployments.ParkedTest do
  # D-216: a person asks the operator to deliver again, or drop, what a subscriber did not take.
  use Ehos.DataCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Deployments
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

    expect(ClusterMock, :request_parked, fn name, request ->
      send(test, {:requested, name, request})
      :ok
    end)

    attrs = %{"action" => "deliver", "consumer" => "ours", "sequence" => 3}

    assert {:ok, %{action: :deliver, consumer: "ours", sequence: 3, id: id}} =
             Deployments.request_parked(c.deployer, c.staging, attrs)

    staging = c.staging.name
    assert_received {:requested, ^staging, %{id: ^id}}

    assert [%{outcome: :allowed, details: %{"application" => name, "request" => ^id}}] =
             recorded("parked_message.deliver")

    assert name == c.application.name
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

  test "says when the cluster does not hold the environment, or does not answer or write", c do
    attrs = %{"action" => "drop", "consumer" => "ours"}

    expect(ClusterMock, :environment_status, fn _name -> {:error, :not_found} end)
    assert Deployments.request_parked(c.deployer, c.staging, attrs) == {:error, :not_found}

    expect(ClusterMock, :environment_status, fn _name -> {:error, :timeout} end)
    assert Deployments.request_parked(c.deployer, c.staging, attrs) == {:error, :cluster_refused}

    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)
    expect(ClusterMock, :request_parked, fn _name, _request -> {:error, :conflict} end)
    assert Deployments.request_parked(c.deployer, c.staging, attrs) == {:error, :cluster_refused}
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
