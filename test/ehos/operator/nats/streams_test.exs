defmodule Ehos.Operator.Nats.StreamsTest do
  # D-206 (#1954): an environment's streams and durable consumers, made from what its deployments
  # carry, kept, removed as grants change, and made again after the server lost them. That NATS
  # takes them is CI's Cluster job's (test/cluster/nats_streams_test.exs).
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.FakeJetStream
  alias Ehos.NatsJwt
  alias Ehos.Operator.KubeMock
  alias Ehos.Operator.Nats.{Keys, Nkey, Streams}

  @moduletag evidence: "D-206"

  doctest Streams

  @namespace "ehos-system"
  @conn %K8s.Conn{}
  @now ~U[2026-11-28 12:00:00Z]
  @week 604_800 * 1_000_000_000

  @invoices "billing.invoice_issued.v1"
  @ledger "office.ledger:inbox:invoices"
  @audit "office.audit:inbox:invoices"

  setup :verify_on_exit!

  setup do
    %{keys: Keys.new(), settings: Ehos.NatsSettings.settings()}
  end

  test "makes a stream for each publisher, and a consumer for each engine consumer granted", c do
    account = FakeJetStream.stub(%{})
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger, @audit]})
    ]

    assert ensure(c, environment([]), deployments) ==
             {:ok, %{streams: ["billing"], consumers: 2, waiting: 0, lost: []}}

    assert_received {:connected_as, jwt}
    assert {:ok, claims} = NatsJwt.verify(jwt)
    assert claims["iss"] == Nkey.public_key(Keys.account(c.keys, "uid-1"))
    assert claims["name"] == "ehos-streams"

    assert FakeJetStream.writes(account) == [
             {:create_stream, stream("billing")},
             {:create_consumer, "billing", consumer("office", @audit, "all")},
             {:create_consumer, "billing", consumer("office", @ledger, "all")}
           ]
  end

  test "makes a new grant's consumer on a stream already there, to take what comes from then on",
       c do
    account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}})
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]})
    ]

    assert ensure(c, environment(["billing"]), deployments) ==
             {:ok, %{streams: ["billing"], consumers: 1, waiting: 0, lost: []}}

    assert FakeJetStream.writes(account) == [
             {:create_consumer, "billing", consumer("office", @ledger, "new")}
           ]
  end

  test "writes nothing when the account holds what is in force", c do
    account =
      FakeJetStream.stub(%{
        "billing" => {stream("billing"), [Streams.consumer_name("office", @invoices, @ledger)]}
      })

    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]})
    ]

    assert ensure(c, environment(["billing"]), deployments) ==
             {:ok, %{streams: ["billing"], consumers: 1, waiting: 0, lost: []}}

    assert FakeJetStream.writes(account) == []
  end

  test "deletes the consumer of a dropped grant, and the stream of an application that no longer publishes",
       c do
    account =
      FakeJetStream.stub(%{
        "billing" =>
          {stream("billing"),
           [
             Streams.consumer_name("office", @invoices, @ledger),
             Streams.consumer_name("office", @invoices, @audit)
           ]},
        "shop" => {stream("shop"), []}
      })

    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]}),
      deployment("shop")
    ]

    assert ensure(c, environment(["billing", "shop"]), deployments) ==
             {:ok, %{streams: ["billing"], consumers: 1, waiting: 0, lost: []}}

    assert FakeJetStream.writes(account) == [
             {:delete_stream, "shop"},
             {:delete_consumer, "billing", Streams.consumer_name("office", @invoices, @audit)}
           ]
  end

  test "a deployment being deleted is not in force", c do
    account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}})
    mock_keys_and_ca(c.keys)

    leaving =
      put_in(
        deployment("billing", publishes: [@invoices]),
        ["metadata", "deletionTimestamp"],
        "2026-11-28T11:00:00Z"
      )

    assert ensure(c, environment(["billing"]), [leaving]) ==
             {:ok, %{streams: [], consumers: 0, waiting: 0, lost: []}}

    assert FakeJetStream.writes(account) == [{:delete_stream, "billing"}]
  end

  # D-206, when the volume is lost: the recorded stream is gone, so is everything in it.
  test "makes again a stream the server lost, says so, and its consumers take all it holds", c do
    account = FakeJetStream.stub(%{})
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]})
    ]

    assert ensure(c, environment(["billing"]), deployments) ==
             {:ok, %{streams: ["billing"], consumers: 1, waiting: 0, lost: ["billing"]}}

    assert FakeJetStream.writes(account) == [
             {:create_stream, stream("billing")},
             {:create_consumer, "billing", consumer("office", @ledger, "all")}
           ]
  end

  test "changes a stream whose limits are not the chart's, and nothing else of it", c do
    old = %{stream("billing") | "max_age" => 3_600 * 1_000_000_000, "max_bytes" => 8_388_608}
    account = FakeJetStream.stub(%{"billing" => {old, []}})
    mock_keys_and_ca(c.keys)

    assert ensure(c, environment(["billing"]), [deployment("billing", publishes: [@invoices])]) ==
             {:ok, %{streams: ["billing"], consumers: 0, waiting: 0, lost: []}}

    assert FakeJetStream.writes(account) == [{:update_stream, stream("billing")}]
  end

  test "a subscription to a publisher with no stream in the environment waits for it", c do
    account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}})
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office",
        subscribes: %{@invoices => [@ledger], "shop.order_placed.v2" => [@ledger]}
      )
    ]

    assert ensure(c, environment(["billing"]), deployments) ==
             {:ok, %{streams: ["billing"], consumers: 1, waiting: 1, lost: []}}

    assert FakeJetStream.writes(account) == [
             {:create_consumer, "billing", consumer("office", @invoices, @ledger, "new")}
           ]
  end

  test "asks nothing of NATS for an environment with no stream recorded and none in force", c do
    deployments = [deployment("office", subscribes: %{@invoices => [@ledger]})]

    assert ensure(c, environment([]), deployments) ==
             {:ok, %{streams: [], consumers: 0, waiting: 1, lost: []}}
  end

  test "reads every page of names the server answers", c do
    names = for n <- 1..5, do: "s#{n}"
    account = FakeJetStream.stub(Map.new(names, &{&1, {stream(&1), []}}), page: 2)
    mock_keys_and_ca(c.keys)

    assert ensure(c, environment(names), []) ==
             {:ok, %{streams: [], consumers: 0, waiting: 0, lost: []}}

    assert FakeJetStream.writes(account) == Enum.map(names, &{:delete_stream, &1})
  end

  test "stops at a request NATS refuses, saying what and why", c do
    FakeJetStream.stub(%{}, refuse: "$JS.API.STREAM.CREATE")
    mock_keys_and_ca(c.keys)

    assert ensure(c, environment([]), [deployment("billing", publishes: [@invoices])]) ==
             {:error, "NATS did not make the stream billing: insufficient resources"}
  end

  test "says that NATS refused the connection as the account", c do
    mock_keys_and_ca(c.keys)

    expect(Ehos.Operator.Nats.ConnectorMock, :connect, fn _settings -> {:error, :econnrefused} end)

    assert ensure(c, environment(["billing"]), []) ==
             {:error, "cannot connect to NATS as the account"}
  end

  describe "a consumer's NATS name" do
    test "never is one of another triple, and holds only letters, digits, - and _" do
      triples = [
        {"office", "billing.invoice_issued.v1", "office.ledger:inbox:invoices"},
        {"office", "billing.invoice.issued.v1", "office.ledger:inbox:invoices"},
        {"office", "billing.invoice_issued.v1", "office.ledger_inbox:invoices"},
        {"office", "billing.invoice_issued.v1", "office_ledger:inbox:invoices"},
        {"office-a", "billing.invoice_issued.v1", "office-a.ledger:inbox:invoices"},
        {"office", "a.b.v1", "office.c:inbox:d"},
        {"office", "a.b_sv1", "office.c:inbox:d"}
      ]

      names = for {a, e, c} <- triples, do: Streams.consumer_name(a, e, c)

      assert length(Enum.uniq(names)) == length(triples)
      assert Enum.all?(names, &Regex.match?(~r/^[a-z0-9_-]+$/, &1))
    end

    test "is cut to 255 characters behind the hash of its parts, past that" do
      long = String.duplicate("x", 200)
      name = Streams.consumer_name("office", "billing.#{long}.v1", "office.#{long}:inbox:a")
      other = Streams.consumer_name("office", "billing.#{long}.v1", "office.#{long}:inbox:b")

      assert byte_size(name) == 255
      assert "_h" <> _hash = name
      assert name != other
    end
  end

  defp ensure(c, environment, deployments),
    do: Streams.ensure(@conn, environment, deployments, c.settings, @now)

  defp environment(recorded),
    do: %{
      "metadata" => %{"name" => "staging", "namespace" => @namespace, "uid" => "uid-1"},
      "spec" => %{"type" => "production"},
      "status" => %{"eventsStreams" => recorded}
    }

  defp deployment(application, opts \\ []) do
    spec =
      %{"application" => application, "environment" => "staging"}
      |> maybe_put(
        "publishes",
        opts[:publishes] && Enum.map(opts[:publishes], &%{"name" => &1, "fields" => ["id"]})
      )
      |> maybe_put(
        "subscribes",
        opts[:subscribes] &&
          Enum.map(opts[:subscribes], fn {name, consumers} ->
            %{"name" => name, "consumers" => consumers}
          end)
      )

    %{"metadata" => %{"name" => "#{application}-staging"}, "spec" => spec}
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp stream(name),
    do: %{
      "name" => name,
      "subjects" => ["#{name}.>"],
      "retention" => "limits",
      "storage" => "file",
      "discard" => "old",
      "max_age" => @week,
      "max_bytes" => 1_073_741_824,
      "num_replicas" => 1
    }

  defp consumer(application, event \\ @invoices, engine_consumer, deliver),
    do: %{
      "durable_name" => Streams.consumer_name(application, event, engine_consumer),
      "filter_subject" => event,
      "deliver_policy" => deliver,
      "ack_policy" => "explicit",
      "ack_wait" => 30_000_000_000,
      "max_ack_pending" => 1_000,
      "max_deliver" => -1,
      "replay_policy" => "instant"
    }

  defp mock_keys_and_ca(keys) do
    %{cert: der} = :public_key.pkix_test_root_cert(~c"EHOS test CA", [])
    pem = :public_key.pem_encode([{:Certificate, der, :not_encrypted}])

    KubeMock
    |> expect(:get, fn @conn, "v1", "Secret", @namespace, "ehos-nats-keys" ->
      {:ok, Keys.secret(keys, @namespace)}
    end)
    |> expect(:get, fn @conn, "v1", "ConfigMap", @namespace, "ehos-nats-ca" ->
      {:ok, %{"data" => %{"ca.crt" => pem}}}
    end)
  end
end
