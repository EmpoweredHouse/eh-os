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
  defp reported(application, counts \\ nil) do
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
        "eventsParked" =>
          %{
            "count" => 8,
            "messages" => [parked.("ours", application.name), parked.("theirs", "payroll")]
          }
          |> then(&if(counts, do: Map.put(&1, "counts", counts), else: &1))
      }
    })
  end

  defp recorded(action),
    do:
      Repo.all(
        from e in Event,
          where: e.action == ^action,
          order_by: e.occurred_at,
          select: %{outcome: e.outcome, reason: e.reason, details: e.details}
      )

  test "asks the operator to deliver a parked message again, and records it", c do
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)
    test = self()

    # #2129: the decision has committed, its record with it, before the request reaches the
    # cluster.
    expect(ClusterMock, :request_parked, fn environment, [request] ->
      send(test, {:requested, environment.id, request, Repo.in_transaction?()})
      {:ok, [request.id]}
    end)

    stub(Ehos.Environments.ShownStatusMock, :forget, fn name ->
      send(test, {:forgot, name})
      :ok
    end)

    attrs = %{"action" => "deliver", "consumer" => "ours", "sequence" => 3}
    assert {:ok, request} = Deployments.request_parked(c.deployer, c.staging, attrs)
    # #2375: the console's pages show the request at their next read, whoever asked.
    assert_received {:forgot, name} when name == c.staging.name

    # #2130: the request names the copy listed at that sequence.
    assert request == %{
             id: request.id,
             action: :deliver,
             consumer: "ours",
             sequence: 3,
             parked_id: "event-5",
             parked_at: ~U[2026-12-04 10:00:00Z]
           }

    staging = c.staging.id
    assert_received {:requested, ^staging, ^request, false}

    id = request.id

    assert [%{outcome: :allowed, details: %{"application" => name, "request" => ^id}}] =
             recorded("parked_message.deliver")

    assert name == c.application.name
    # Taken by the cluster: nothing is left to write again.
    assert Repo.all(ParkedRequest) == []
  end

  # #2432: each request reads the cluster; past its limit, a person's request reads nothing and is
  # not recorded.
  test "refuses a person's requests past 30 a minute in an environment, reading nothing", c do
    key = "parked_message:#{c.deployer.person.id}:#{c.staging.id}"
    expect(Ehos.RateLimitMock, :hit, fn ^key, 60_000, 30, 1 -> {:deny, 5_000} end)

    attrs = %{"action" => "deliver", "consumer" => "ours", "sequence" => 3}

    assert Deployments.request_parked(c.deployer, c.staging, attrs) ==
             {:error, {:rate_limited, 5_000}}

    assert recorded("parked_message.deliver") == []
  end

  test "refuses a sequence the operator did not list of that consumer, or listed unparked", c do
    status = reported(c.application)
    stub(ClusterMock, :environment_status, fn _name -> {:ok, status} end)

    test = self()
    stub(Ehos.Environments.ShownStatusMock, :forget, fn name -> send(test, {:forgot, name}) end)

    attrs = %{"action" => "drop", "consumer" => "ours", "sequence" => 4}
    assert Deployments.request_parked(c.deployer, c.staging, attrs) == {:error, :not_found}
    refute_received {:forgot, _name}

    # A copy listed without when it was parked could not be told from another.
    status = update_in(status, [:parked, :messages, Access.at(0)], &%{&1 | parked_at: nil})
    stub(ClusterMock, :environment_status, fn _name -> {:ok, status} end)
    attrs = %{"action" => "drop", "consumer" => "ours", "sequence" => 3}
    assert Deployments.request_parked(c.deployer, c.staging, attrs) == {:error, :not_found}
    assert Repo.all(ParkedRequest) == []
  end

  test "records the message the caller chose at a sequence, and refuses another message there",
       c do
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)
    expect(ClusterMock, :request_parked, fn _environment, [request] -> {:ok, [request.id]} end)

    chosen = %{
      "action" => "drop",
      "consumer" => "ours",
      "sequence" => 3,
      "parked_id" => "event-5"
    }

    assert {:ok, %{parked_id: "event-5"}} =
             Deployments.request_parked(c.deployer, c.staging, chosen)

    # The stream was made again after the page was read: another message has sequence 3 now.
    other = %{chosen | "parked_id" => "event-4"}
    assert Deployments.request_parked(c.deployer, c.staging, other) == {:error, :not_found}

    assert [%{outcome: :allowed}, %{outcome: :refused, details: %{"parked_id" => "event-4"}}] =
             Enum.sort_by(recorded("parked_message.drop"), & &1.outcome)
  end

  # D-218: a request that waits for room holds a place of the environment's 100 while it waits.
  test "refuses to deliver again for a consumer whose request waits, and still drops", c do
    waiting = %{
      id: "r-1",
      action: :deliver,
      consumer: "ours",
      sequence: nil,
      parked_id: nil,
      parked_at: nil,
      waiting: "no room",
      waiting_sequence: nil
    }

    status = put_in(reported(c.application), [:parked, :requested], [waiting])
    stub(ClusterMock, :environment_status, fn _name -> {:ok, status} end)
    expect(ClusterMock, :request_parked, fn _environment, [request] -> {:ok, [request.id]} end)

    deliver = %{"action" => "deliver", "consumer" => "ours"}

    assert Deployments.request_parked(c.deployer, c.staging, deliver) ==
             {:error, :delivery_waiting}

    assert {:ok, %{action: :drop}} =
             Deployments.request_parked(c.deployer, c.staging, %{deliver | "action" => "drop"})
  end

  test "keeps a decided request the cluster did not take, and writes it on a later pass", c do
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)
    expect(ClusterMock, :request_parked, fn _environment, _requests -> {:error, :timeout} end)
    attrs = %{"action" => "drop", "consumer" => "ours"}

    log =
      capture_log(fn ->
        assert {:ok, request} = Deployments.request_parked(c.deployer, c.staging, attrs)
        send(self(), {:request, request})
      end)

    assert_received {:request, request}
    assert log =~ "1 requests about parked messages in #{c.staging.name} are on the next pass"
    assert [%{outcome: :allowed}] = recorded("parked_message.drop")
    assert [%ParkedRequest{id: id}] = Repo.all(ParkedRequest)
    assert id == request.id

    staging = c.staging.name

    expect(ClusterMock, :request_parked, fn %{name: ^staging}, [^request] ->
      {:ok, [request.id]}
    end)

    assert Deployments.write_parked_requests() == 1
    assert Repo.all(ParkedRequest) == []
  end

  test "writes the requests of an environment in the order they were decided, in one write", c do
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)
    expect(ClusterMock, :request_parked, fn _environment, [_drop] -> {:error, :timeout} end)
    test = self()

    capture_log(fn ->
      attrs = %{"action" => "drop", "consumer" => "ours", "sequence" => 3}
      assert {:ok, _drop} = Deployments.request_parked(c.deployer, c.staging, attrs)
    end)

    # A later request goes with the one the cluster did not take, after it.
    expect(ClusterMock, :request_parked, fn _environment, requests ->
      send(test, {:requested, Enum.map(requests, &{&1.action, &1.sequence})})
      {:ok, Enum.map(requests, & &1.id)}
    end)

    attrs = %{"action" => "deliver", "consumer" => "ours"}
    assert {:ok, _deliver} = Deployments.request_parked(c.deployer, c.staging, attrs)
    assert_received {:requested, [drop: 3, deliver: nil]}
    assert Repo.all(ParkedRequest) == []
  end

  test "keeps the requests the environment's object could not hold yet, for a later write", c do
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)
    expect(ClusterMock, :request_parked, fn _environment, [_first] -> {:error, :timeout} end)
    attrs = %{"action" => "drop", "consumer" => "ours"}

    log =
      capture_log(fn ->
        assert {:ok, first} = Deployments.request_parked(c.deployer, c.staging, attrs)
        send(self(), {:first, first.id})
      end)

    assert log =~ "are on the next pass"
    assert_received {:first, first}

    # The object held one place more: the second request waits for a later write.
    expect(ClusterMock, :request_parked, fn _environment, [%{id: ^first}, _second] ->
      {:ok, [first]}
    end)

    assert {:ok, second} = Deployments.request_parked(c.deployer, c.staging, attrs)
    assert [%ParkedRequest{id: id}] = Repo.all(ParkedRequest)
    assert id == second.id
    assert first != second.id
  end

  test "refuses a request in an environment removed meanwhile", c do
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)

    Repo.update_all(from(e in Ehos.Environments.Environment, where: e.id == ^c.staging.id),
      set: [removed_at: DateTime.utc_now(:second)]
    )

    attrs = %{"action" => "drop", "consumer" => "ours"}
    assert Deployments.request_parked(c.deployer, c.staging, attrs) == {:error, :not_found}
    assert Repo.all(ParkedRequest) == []
  end

  test "drops the requests of a removed environment, or of one whose object is gone", c do
    other = environment_fixture()
    bind_role(person_fixture(), "ehos.administrator")

    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)
    stub(ClusterMock, :request_parked, fn _environment, _requests -> {:error, :timeout} end)
    attrs = %{"action" => "drop", "consumer" => "ours"}

    capture_log(fn ->
      assert {:ok, _gone} = Deployments.request_parked(c.deployer, c.staging, attrs)
    end)

    Repo.insert!(%ParkedRequest{
      id: Ecto.UUID.generate(),
      environment_id: other.id,
      action: :drop,
      consumer: "ours"
    })

    Repo.update_all(from(e in Ehos.Environments.Environment, where: e.id == ^other.id),
      set: [removed_at: DateTime.utc_now(:second)]
    )

    # The removed environment's request is never written: a new environment may take its name.
    staging = c.staging.name

    expect(ClusterMock, :request_parked, fn %{name: ^staging}, [_request] ->
      {:error, :not_found}
    end)

    log = capture_log(fn -> assert Deployments.write_parked_requests() == 1 end)
    assert log =~ "1 requests about parked messages in #{staging} are dropped"
    assert [%ParkedRequest{environment_id: removed}] = Repo.all(ParkedRequest)
    assert removed == other.id
  end

  # #2172: a request the cluster may have taken long ago, and the operator forgotten, is not
  # written again, where the operator could do it twice.
  test "drops, and logs, a request the cluster did not take within an hour of its decision", c do
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)
    expect(ClusterMock, :request_parked, fn _environment, [_drop] -> {:error, :timeout} end)
    attrs = %{"action" => "drop", "consumer" => "ours"}

    capture_log(fn ->
      assert {:ok, old} = Deployments.request_parked(c.deployer, c.staging, attrs)

      decide_61_minutes_ago(from(r in ParkedRequest, where: r.id == ^old.id))
    end)

    # A later decision does not write it with its own; the poller drops it.
    test = self()

    expect(ClusterMock, :request_parked, fn _environment, requests ->
      send(test, {:requested, Enum.map(requests, & &1.action)})
      {:error, :timeout}
    end)

    capture_log(fn ->
      assert {:ok, _deliver} =
               Deployments.request_parked(c.deployer, c.staging, %{attrs | "action" => "deliver"})
    end)

    assert_received {:requested, [:deliver]}

    expect(ClusterMock, :request_parked, fn _environment, [%{action: :deliver}] ->
      {:error, :timeout}
    end)

    log = capture_log(fn -> assert Deployments.write_parked_requests() == 1 end)

    assert log =~
             "1 requests about parked messages in #{c.staging.name} are dropped: EHOS did not"

    assert [%ParkedRequest{action: :deliver}] = Repo.all(ParkedRequest)
  end

  test "leaves out of an environment's write a request that passed its hour during an earlier write",
       c do
    for environment <- [c.staging, c.production] do
      Repo.insert!(%ParkedRequest{
        id: Ecto.UUID.generate(),
        environment_id: environment.id,
        action: :drop,
        consumer: "ours"
      })
    end

    # Whichever environment is written first takes the hour of the other's request with it.
    expect(ClusterMock, :request_parked, fn environment, [%{id: id}] ->
      decide_61_minutes_ago(from(r in ParkedRequest, where: r.environment_id != ^environment.id))

      {:ok, [id]}
    end)

    assert Deployments.write_parked_requests() == 1
    assert [%ParkedRequest{}] = Repo.all(ParkedRequest)
  end

  # #2172's review: the hour is counted in UTC, as the row's time is written, whatever the
  # database's session time zone.
  test "keeps a request just decided where the database's sessions are behind UTC", c do
    Repo.query!("SET LOCAL TIME ZONE 'America/New_York'")
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)
    test = self()

    expect(ClusterMock, :request_parked, fn _environment, requests ->
      send(test, {:requested, length(requests)})
      {:error, :timeout}
    end)

    capture_log(fn ->
      assert {:ok, _drop} =
               Deployments.request_parked(c.deployer, c.staging, %{
                 "action" => "drop",
                 "consumer" => "ours"
               })
    end)

    assert_received {:requested, 1}
    expect(ClusterMock, :request_parked, fn _environment, [_drop] -> {:error, :timeout} end)
    capture_log(fn -> assert Deployments.write_parked_requests() == 0 end)
    assert [%ParkedRequest{}] = Repo.all(ParkedRequest)
  end

  # #2172's review: a request past its hour is never written, so it takes no room.
  test "leaves out of the 100 the requests decided more than an hour before", c do
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)
    stub(ClusterMock, :request_parked, fn _environment, _requests -> {:error, :timeout} end)
    old = DateTime.add(DateTime.utc_now(), -2, :hour)

    Repo.insert_all(
      ParkedRequest,
      for(
        _n <- 1..100,
        do: %{
          id: Ecto.UUID.generate(),
          environment_id: c.staging.id,
          action: :drop,
          consumer: "ours",
          inserted_at: old
        }
      )
    )

    capture_log(fn ->
      assert {:ok, _drop} =
               Deployments.request_parked(c.deployer, c.staging, %{
                 "action" => "drop",
                 "consumer" => "ours"
               })
    end)
  end

  test "refuses a request past the 100 that an environment holds for the operator", c do
    pending =
      for n <- 1..60,
          do: %{
            id: "r-#{n}",
            action: :drop,
            consumer: "ours",
            sequence: nil,
            parked_id: nil,
            parked_at: nil,
            waiting: nil,
            waiting_sequence: nil
          }

    status = put_in(reported(c.application), [:parked, :requested], pending)
    stub(ClusterMock, :environment_status, fn _name -> {:ok, status} end)

    Repo.insert_all(
      ParkedRequest,
      for(
        _n <- 1..39,
        do: %{
          id: Ecto.UUID.generate(),
          environment_id: c.staging.id,
          action: :drop,
          consumer: "ours",
          inserted_at: DateTime.utc_now()
        }
      )
    )

    stub(ClusterMock, :request_parked, fn _environment, _requests -> {:error, :timeout} end)
    attrs = %{"action" => "drop", "consumer" => "ours"}

    capture_log(fn ->
      assert {:ok, _100th} = Deployments.request_parked(c.deployer, c.staging, attrs)
    end)

    assert Deployments.request_parked(c.deployer, c.staging, attrs) ==
             {:error, :too_many_waiting}

    assert [_allowed, %{outcome: :refused, reason: "too_many_waiting"}] =
             recorded("parked_message.drop")
  end

  test "drops every parked message of a consumer", c do
    stub(ClusterMock, :environment_status, fn _name -> {:ok, reported(c.application)} end)

    expect(ClusterMock, :request_parked, fn _environment,
                                            [%{action: :drop, sequence: nil} = request] ->
      {:ok, [request.id]}
    end)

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

    expect(ClusterMock, :request_parked, fn _environment, [%{action: :drop} = request] ->
      {:ok, [request.id]}
    end)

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
          %{"action" => "drop", "consumer" => "ours", "sequence" => "3"},
          %{"action" => "drop", "consumer" => "ours", "parked_id" => "event-5"},
          %{"action" => "drop", "consumer" => "ours", "sequence" => 3, "parked_id" => ""}
        ] do
      assert Deployments.request_parked(c.deployer, c.staging, attrs) == {:error, :invalid}
    end
  end

  # #2289: the count, too, is of the applications the person may see.
  test "shows the parked messages of the applications a person may see, and counts only those",
       c do
    # Some of the application's messages are of a consumer no record names, as one removed.
    counts = [
      %{"application" => c.application.name, "count" => 7},
      %{"application" => "payroll", "count" => 5}
    ]

    shown = Deployments.parked(reported(c.application, counts), MapSet.new([c.application.name]))

    assert %{count: 7, messages: [%{consumer: "ours"}]} = shown
  end

  test "counts the messages it lists when the operator gave no count of each consumer", c do
    shown = Deployments.parked(reported(c.application), MapSet.new([c.application.name]))

    assert %{count: 1, messages: [%{consumer: "ours"}]} = shown
  end

  # On the database's clock, which the hour is counted on: a container's can be minutes behind the
  # computer's after it slept (#2812).
  defp decide_61_minutes_ago(requests) do
    Repo.update_all(
      from(r in requests,
        update: [
          set: [
            inserted_at:
              fragment("timezone('UTC', statement_timestamp()) - interval '61 minutes'")
          ]
        ]
      ),
      []
    )
  end
end
