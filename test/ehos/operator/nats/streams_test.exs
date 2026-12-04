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
             {:ok,
              %{
                published: ["billing"],
                streams: ["billing"],
                consumers: 2,
                waiting: 0,
                lost: [],
                refused: []
              }}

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

  # A grant is in force from when its deployment is written, and its consumer is made at the
  # environment's next pass: what was published in between reaches it.
  test "makes a new grant's consumer on a stream already there, from minutes before the pass",
       c do
    account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}})
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]})
    ]

    assert ensure(c, environment(["billing"]), deployments) ==
             {:ok,
              %{
                published: ["billing"],
                streams: ["billing"],
                consumers: 1,
                waiting: 0,
                lost: [],
                refused: []
              }}

    assert FakeJetStream.writes(account) == [
             {:create_consumer, "billing", consumer("office", @ledger, :recent)}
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
             {:ok,
              %{
                published: ["billing"],
                streams: ["billing"],
                consumers: 1,
                waiting: 0,
                lost: [],
                refused: []
              }}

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
             {:ok,
              %{
                published: ["billing"],
                streams: ["billing"],
                consumers: 1,
                waiting: 0,
                lost: [],
                refused: []
              }}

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
             {:ok, %{published: [], streams: [], consumers: 0, waiting: 0, lost: [], refused: []}}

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
             {:ok,
              %{
                published: ["billing"],
                streams: ["billing"],
                consumers: 1,
                waiting: 0,
                lost: ["billing"],
                refused: []
              }}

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
             {:ok,
              %{
                published: ["billing"],
                streams: ["billing"],
                consumers: 0,
                waiting: 0,
                lost: [],
                refused: []
              }}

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
             {:ok,
              %{
                published: ["billing"],
                streams: ["billing"],
                consumers: 1,
                waiting: 1,
                lost: [],
                refused: []
              }}

    assert FakeJetStream.writes(account) == [
             {:create_consumer, "billing", consumer("office", @invoices, @ledger, :recent)}
           ]
  end

  test "asks nothing of NATS for an environment with no stream recorded and none in force", c do
    deployments = [deployment("office", subscribes: %{@invoices => [@ledger]})]

    assert ensure(c, environment([]), deployments) ==
             {:ok, %{published: [], streams: [], consumers: 0, waiting: 1, lost: [], refused: []}}
  end

  test "reads every page of names the server answers", c do
    names = for n <- 1..5, do: "s#{n}"
    account = FakeJetStream.stub(Map.new(names, &{&1, {stream(&1), []}}), page: 2)
    mock_keys_and_ca(c.keys)

    assert ensure(c, environment(names), []) ==
             {:ok, %{published: [], streams: [], consumers: 0, waiting: 0, lost: [], refused: []}}

    assert FakeJetStream.writes(account) == Enum.map(names, &{:delete_stream, &1})
  end

  test "says each request NATS refuses, and goes on with the rest", c do
    FakeJetStream.stub(%{}, refuse: "$JS.API.STREAM.CREATE.billing")
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("shop", publishes: ["shop.order_placed.v2"])
    ]

    assert ensure(c, environment([]), deployments) ==
             {:ok,
              %{
                published: ["billing", "shop"],
                streams: ["shop"],
                consumers: 0,
                waiting: 0,
                lost: [],
                refused: ["NATS did not make the stream billing: insufficient resources"]
              }}
  end

  # #1954's review: with the chart's 1 stream for an ephemeral environment, a second publisher's
  # stream is refused, and the first one's subscribers still get their consumers.
  test "makes the consumers of the streams there when the account refuses another stream", c do
    account = FakeJetStream.stub(%{}, max_streams: 1)
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office",
        subscribes: %{@invoices => [@ledger], "shop.order_placed.v2" => [@ledger]}
      ),
      deployment("shop", publishes: ["shop.order_placed.v2"])
    ]

    assert ensure(c, environment([]), deployments) ==
             {:ok,
              %{
                published: ["billing", "shop"],
                streams: ["billing"],
                consumers: 1,
                waiting: 0,
                lost: [],
                refused: ["NATS did not make the stream shop: maximum number of streams reached"]
              }}

    assert FakeJetStream.writes(account) == [
             {:create_stream, stream("billing")},
             {:create_consumer, "billing", consumer("office", @ledger, "all")}
           ]
  end

  # #1954's review: an account at its limit has room for a grant that moved only once the consumer
  # of the grant dropped is deleted, whichever stream either is on.
  test "deletes the consumers of dropped grants before it makes any, at the account's limit", c do
    order = "shop.order_placed.v2"

    account =
      FakeJetStream.stub(
        %{
          "billing" => {stream("billing"), []},
          "shop" => {stream("shop"), [Streams.consumer_name("office", order, @ledger)]}
        },
        max_consumers: 1
      )

    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("shop", publishes: [order]),
      deployment("office", subscribes: %{@invoices => [@ledger]})
    ]

    assert ensure(c, environment(["billing", "shop"]), deployments) ==
             {:ok,
              %{
                published: ["billing", "shop"],
                streams: ["billing", "shop"],
                consumers: 1,
                waiting: 0,
                lost: [],
                refused: []
              }}

    assert FakeJetStream.writes(account) == [
             {:delete_consumer, "shop", Streams.consumer_name("office", order, @ledger)},
             {:create_consumer, "billing", consumer("office", @ledger, :recent)}
           ]
  end

  # #1954's review: a pass that remakes a lost stream and is then refused a consumer still says
  # the stream was lost, and records it.
  test "says a lost stream, and records the streams there, when NATS refuses a consumer", c do
    FakeJetStream.stub(%{}, refuse: "$JS.API.CONSUMER.CREATE")
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]})
    ]

    assert {:ok, %{streams: ["billing"], consumers: 0, lost: ["billing"], refused: [refused]}} =
             ensure(c, environment(["billing"]), deployments)

    assert refused =~ "NATS did not make the consumer"
  end

  # #1954's review: a stream deleted in a pass that NATS then refuses something is not recorded,
  # so its return is not taken for a loss.
  test "records no stream it deleted, also when NATS refuses something after", c do
    FakeJetStream.stub(%{"shop" => {stream("shop"), []}}, refuse: "$JS.API.STREAM.CREATE")
    mock_keys_and_ca(c.keys)

    assert ensure(c, environment(["shop"]), [deployment("billing", publishes: [@invoices])]) ==
             {:ok,
              %{
                published: ["billing"],
                streams: [],
                consumers: 0,
                waiting: 0,
                lost: [],
                refused: ["NATS did not make the stream billing: insufficient resources"]
              }}
  end

  # #1954's second review: one refused consumer, as at the account's limit, is enough for a pass.
  test "tries no more consumers once NATS refuses one, and says how many wait", c do
    account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}}, max_consumers: 1)
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger, @audit, "office.c:inbox:d"]})
    ]

    assert ensure(c, environment(["billing"]), deployments) ==
             {:ok,
              %{
                published: ["billing"],
                streams: ["billing"],
                consumers: 1,
                waiting: 0,
                lost: [],
                refused: [
                  "NATS did not make the consumer #{Streams.consumer_name("office", @invoices, "office.c:inbox:d")} " <>
                    "of billing: maximum consumers limit reached",
                  "1 more consumers are not tried in this pass"
                ]
              }}

    assert length(FakeJetStream.writes(account)) == 1
  end

  # #1954's second review: a server that stops answering stops the pass, which then waits 5 seconds
  # for no other request.
  test "stops at a request NATS does not answer", c do
    account =
      FakeJetStream.stub(%{"shop" => {stream("shop"), []}},
        unanswered: "$JS.API.STREAM.DELETE"
      )

    mock_keys_and_ca(c.keys)

    assert ensure(c, environment(["shop"]), [deployment("billing", publishes: [@invoices])]) ==
             {:ok,
              %{
                published: ["billing"],
                streams: ["shop"],
                consumers: 0,
                waiting: 0,
                lost: [],
                refused: ["NATS did not answer within 5 seconds"]
              }}

    assert FakeJetStream.writes(account) == []
  end

  # #1957's review: a stream gone before its consumers are listed is made again with them, and a
  # stream made in the pass that was not recorded is no loss.
  test "makes again, with its consumers, a stream gone before its consumers are listed", c do
    for {recorded, lost} <- [{["billing"], ["billing"]}, {[], []}] do
      account = FakeJetStream.stub(%{}, gone: %{"billing" => :not_found})
      mock_keys_and_ca(c.keys)

      deployments = [
        deployment("billing", publishes: [@invoices]),
        deployment("office", subscribes: %{@invoices => [@ledger]})
      ]

      assert ensure(c, environment(recorded), deployments) ==
               {:ok,
                %{
                  published: ["billing"],
                  streams: ["billing"],
                  consumers: 1,
                  waiting: 0,
                  lost: lost,
                  refused: []
                }}

      assert FakeJetStream.writes(account) == [
               {:create_stream, stream("billing")},
               {:create_consumer, "billing", consumer("office", @ledger, "all")}
             ]
    end
  end

  # #1957's review: a consumer listing with no answer stops the pass too.
  test "stops at a listing of consumers NATS does not answer", c do
    account =
      FakeJetStream.stub(
        %{"billing" => {stream("billing"), []}, "shop" => {stream("shop"), []}},
        unanswered: "$JS.API.CONSUMER.NAMES"
      )

    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("shop", publishes: ["shop.order_placed.v2"])
    ]

    assert ensure(c, environment(["billing", "shop"]), deployments) ==
             {:ok,
              %{
                published: ["billing", "shop"],
                streams: ["billing", "shop"],
                consumers: 0,
                waiting: 0,
                lost: [],
                refused: ["NATS did not answer within 5 seconds"]
              }}

    assert FakeJetStream.writes(account) == []
  end

  # #1954's second review: nothing answering the API says nothing of the streams, so none is taken
  # for lost.
  test "takes no stream for lost while nothing answers the account's JetStream API", c do
    FakeJetStream.stub(%{}, no_jetstream: true)
    mock_keys_and_ca(c.keys)

    assert ensure(c, environment(["billing"]), [deployment("billing", publishes: [@invoices])]) ==
             {:error, "nothing in NATS answers the account's JetStream API"}
  end

  # #1954's second review: a stream gone between the listing and the pass's own question is made
  # again, with its consumers, and a recorded one is a loss (#1957's review).
  test "makes the consumers of a stream made again in the pass, whatever its listing said", c do
    held = Streams.consumer_name("office", @invoices, @ledger)
    account = FakeJetStream.stub(%{}, gone: %{"billing" => [held]})
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]})
    ]

    assert ensure(c, environment(["billing"]), deployments) ==
             {:ok,
              %{
                published: ["billing"],
                streams: ["billing"],
                consumers: 1,
                waiting: 0,
                lost: ["billing"],
                refused: []
              }}

    assert FakeJetStream.writes(account) == [
             {:create_stream, stream("billing")},
             {:create_consumer, "billing", consumer("office", @ledger, "all")}
           ]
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

  # #2107: how each consumer takes its messages, read in the pass that made it, with what its
  # stream holds of its event.
  test "reads how each consumer in place takes its messages, and what its stream holds", c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)
    held = %{"messages" => 9, "bytes" => 900, "first_seq" => 3, "subjects" => %{@invoices => 4}}

    taken = %{
      "num_pending" => 2,
      "num_ack_pending" => 1,
      "num_redelivered" => 1,
      "ack_floor" => %{"consumer_seq" => 5, "stream_seq" => 6}
    }

    FakeJetStream.stub(
      %{"billing" => {stream("billing"), [ledger]}},
      state: %{"billing" => held},
      consumer_info: %{{"billing", ledger} => taken}
    )

    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]})
    ]

    assert {:ok, %{delivery: delivery, unread: []}} =
             read(c, environment(["billing"]), deployments)

    assert delivery == [
             %{
               name: ledger,
               application: "office",
               event: @invoices,
               engine_consumer: @ledger,
               stream: "billing",
               consumer: Map.put(taken, "config", %{}),
               stream_info: %{"config" => stream("billing"), "state" => held}
             }
           ]
  end

  test "leaves out of what is in place a consumer NATS no longer holds", c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)
    audit = Streams.consumer_name("office", @invoices, @audit)

    FakeJetStream.stub(%{"billing" => {stream("billing"), [ledger, audit]}},
      consumer_info: %{{"billing", ledger} => :gone}
    )

    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger, @audit]})
    ]

    assert {:ok, %{consumers: 1, delivery: [%{name: ^audit}], unread: [], in_place: [^audit]}} =
             read(c, environment(["billing"]), deployments)
  end

  test "says why NATS said nothing of a consumer, and reads the others", c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)

    FakeJetStream.stub(%{"billing" => {stream("billing"), [ledger]}},
      refuse: "$JS.API.CONSUMER.INFO."
    )

    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]})
    ]

    assert read(c, environment(["billing"]), deployments) ==
             {:ok,
              %{
                published: ["billing"],
                streams: ["billing"],
                consumers: 1,
                waiting: 0,
                lost: [],
                refused: [],
                delivery: [],
                unread: [
                  "NATS did not say what the consumer #{ledger} of billing holds: " <>
                    "insufficient resources"
                ],
                in_place: [ledger]
              }}
  end

  test "stops reading the consumers at the first request NATS does not answer", c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)
    audit = Streams.consumer_name("office", @invoices, @audit)

    account =
      FakeJetStream.stub(%{"billing" => {stream("billing"), [audit, ledger]}},
        unanswered: "$JS.API.CONSUMER.INFO."
      )

    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger, @audit]})
    ]

    assert {:ok, %{delivery: [], unread: [unanswered]}} =
             read(c, environment(["billing"]), deployments)

    assert unanswered == "NATS did not answer within 5 seconds"
    assert FakeJetStream.writes(account) == []
  end

  test "reads no consumer once the pass stopped because NATS did not answer", c do
    FakeJetStream.stub(%{}, unanswered: "$JS.API.CONSUMER.CREATE.")
    mock_keys_and_ca(c.keys)

    # Two to make: the pass says the second was not tried, after the request NATS did not answer.
    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger, @audit]})
    ]

    assert {:ok, %{delivery: [], unread: [stopped]}} = read(c, environment([]), deployments)
    assert stopped == "NATS did not answer before the operator read the durable consumers"
  end

  test "reads what is in place once the pass stopped at a refusal", c do
    FakeJetStream.stub(%{}, max_consumers: 1)
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger, @audit]})
    ]

    assert {:ok, %{consumers: 1, delivery: [%{engine_consumer: @audit}], unread: []}} =
             read(c, environment([]), deployments)
  end

  test "says why NATS said nothing of a stream, and reads none of its consumers", c do
    FakeJetStream.stub(%{}, refuse: "$JS.API.STREAM.INFO.")
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]})
    ]

    assert {:ok, %{delivery: [], unread: [refused]}} = read(c, environment([]), deployments)
    assert refused == "NATS did not say what billing holds: insufficient resources"
  end

  # What a pass made; what it read of the consumers is the tests' below that name it.
  defp ensure(c, environment, deployments) do
    with {:ok, result} <- read(c, environment, deployments),
         do: {:ok, Map.drop(result, [:delivery, :unread, :in_place])}
  end

  defp read(c, environment, deployments),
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

  defp consumer(application, event \\ @invoices, engine_consumer, deliver) do
    %{
      "durable_name" => Streams.consumer_name(application, event, engine_consumer),
      "filter_subject" => event,
      "ack_policy" => "explicit",
      "ack_wait" => 30_000_000_000,
      "max_ack_pending" => 1_000,
      "max_deliver" => -1,
      "replay_policy" => "instant"
    }
    |> Map.merge(delivery(deliver))
  end

  defp delivery("all"), do: %{"deliver_policy" => "all"}

  defp delivery(:recent),
    do: %{"deliver_policy" => "by_start_time", "opt_start_time" => "2026-11-28T11:55:00Z"}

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
