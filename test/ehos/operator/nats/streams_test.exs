defmodule Ehos.Operator.Nats.StreamsTest do
  # D-206 (#1954): an environment's streams and durable consumers, made from what its deployments
  # carry, kept, removed as grants change, and made again after the server lost them. That NATS
  # takes them is CI's Cluster job's (test/cluster/nats_streams_test.exs).
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.FakeJetStream
  alias Ehos.NatsJwt
  alias Ehos.Operator.KubeMock
  alias Ehos.Operator.Nats.{Floors, Keys, Nkey, Parking, Streams}

  @moduletag evidence: "D-206"

  doctest Streams
  doctest Ehos.Operator.Nats.Parking

  @namespace "ehos-system"
  @conn %K8s.Conn{}
  @now ~U[2026-11-28 12:00:00Z]
  # #2307: a time at which a pass reads the advisories before the requests.
  @advisories_first ~U[2026-11-28 12:00:01Z]
  @week 604_800 * 1_000_000_000
  # D-216: the waits between a consumer's ten deliveries, in seconds.
  @backoff [30, 60, 120, 300, 600, 1_800, 3_600, 7_200, 14_400]

  @invoices "billing.invoice_issued.v1"
  @no_room "If the operator delivers the message again now, the stream of the publisher drops " <>
             "a message that a subscriber has not taken. The request waits until the subscribers " <>
             "take more messages."
  @ledger "office.ledger:inbox:invoices"
  @books "payroll.books:inbox:invoices"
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

    assert writes(account) == [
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

    assert writes(account) == [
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

    assert writes(account) == []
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

    assert writes(account) == [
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

    assert writes(account) == [{:delete_stream, "billing"}]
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

    assert writes(account) == [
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

    assert writes(account) == [{:update_stream, stream("billing")}]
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

    assert writes(account) == [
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

    assert writes(account) == Enum.map(names, &{:delete_stream, &1})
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
                refused: [
                  "NATS did not make the stream shop: maximum number of streams reached",
                  "NATS did not make the stream EHOS_PARKING: maximum number of streams reached",
                  "NATS did not make the stream EHOS_PARKED: maximum number of streams reached"
                ]
              }}

    # With no stream to take its advisories, a consumer delivers without a limit (D-216).
    assert writes(account) == [
             {:create_stream, stream("billing")},
             {:create_consumer, "billing",
              Map.put(consumer("office", @ledger, "all"), "max_deliver", -1)}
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

    assert writes(account) == [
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
                refused: [
                  "NATS did not make the stream billing: insufficient resources",
                  "NATS did not make the stream EHOS_PARKING: insufficient resources",
                  "NATS did not make the stream EHOS_PARKED: insufficient resources"
                ]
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

    assert length(writes(account)) == 1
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

    assert writes(account) == []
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

      assert writes(account) == [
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
        unanswered: "$JS.API.CONSUMER.LIST"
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

    assert writes(account) == []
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

    assert writes(account) == [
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

  # #2289: the operator counts the parked messages of each application from its consumers' names.
  describe "the application of a consumer's NATS name" do
    test "is the application the name was made for, also past 255 characters" do
      long = String.duplicate("x", 200)

      for {application, event, engine} <- [
            {"office", @invoices, @ledger},
            {"office-a_b", "billing.invoice_sissued.v1", "office.ledger:inbox:a"},
            {"office", "billing.#{long}.v1", "office.#{long}:inbox:a"}
          ] do
        name = Streams.consumer_name(application, event, engine)
        assert Streams.consumer_application(name) == application
      end
    end

    test "is none for a name EHOS did not make" do
      for name <- ["office", "office_x", "office_", ""] do
        assert Streams.consumer_application(name) == nil
      end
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
                in_place: [ledger],
                awaited: []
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
    assert writes(account) == []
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

  # #2127: a NATS that answers slowly does not hold the pass: the reads have one time for all of
  # them, and the consumers not read by then keep their records until a later pass reads them.
  test "stops reading the consumers once the time the pass gives them is out", c do
    FakeJetStream.stub(
      %{"billing" => {stream("billing"), []}},
      slow: {"$JS.API.CONSUMER.INFO.", 200}
    )

    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger, @audit]}),
      deployment("payroll", subscribes: %{@invoices => [@books]})
    ]

    started = System.monotonic_time(:millisecond)

    assert {:ok, %{consumers: 3, delivery: delivery, unread: [late]}} =
             Streams.ensure(@conn, environment([]), deployments, c.settings, @now,
               delivery_within: 300
             )

    # The reads end with the read under way at the time: never the 600 ms of all three.
    assert System.monotonic_time(:millisecond) - started < 550

    # The first read begins at once, and the third could only begin past the time; a slow machine
    # may begin the second past it too.
    assert length(delivery) in 1..2

    assert late ==
             "the time a pass gives the reads ran out after they reached #{length(delivery)} of 3 " <>
               "durable consumers"
  end

  # #2127's review: the time is not spent on every stream before any consumer is read.
  test "reads a stream's consumers before the next stream, so a slow NATS still reads some", c do
    FakeJetStream.stub(%{}, slow: {"$JS.API.STREAM.INFO.", 400})
    mock_keys_and_ca(c.keys)
    paid = "payroll.salary_paid.v1"

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("payroll", publishes: [paid]),
      deployment("office", subscribes: %{@invoices => [@ledger], paid => [@audit]})
    ]

    assert {:ok, %{delivery: [_read], unread: [late]}} =
             Streams.ensure(@conn, environment([]), deployments, c.settings, @now,
               delivery_within: 600
             )

    assert late ==
             "the time a pass gives the reads ran out after they reached 1 of 2 durable consumers"
  end

  test "reads the consumers in another order on each pass, so a slow NATS starves none", c do
    FakeJetStream.stub(%{"billing" => {stream("billing"), []}})

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger, @audit]}),
      deployment("payroll", subscribes: %{@invoices => [@books]})
    ]

    # The pass reads them in this order, which `delivery` keeps.
    orders =
      for pass <- 0..9, uniq: true do
        mock_keys_and_ca(c.keys)
        now = DateTime.add(@now, 30 * pass)

        assert {:ok, %{delivery: delivery}} =
                 Streams.ensure(@conn, environment([]), deployments, c.settings, now)

        Enum.map(delivery, & &1.name)
      end

    assert length(orders) > 1
  end

  # #2287: a NATS that answers each request slowly does not hold the whole pass either: no step
  # begins work once the time the pass has is out, and what it did not begin waits for the next.
  test "begins nothing once the time the pass has is out, and leaves the rest for the next", c do
    account = FakeJetStream.stub(%{}, slow: {"$JS.API.CONSUMER.CREATE.", 400})
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger, @audit]}),
      deployment("payroll", subscribes: %{@invoices => [@books]})
    ]

    started = System.monotonic_time(:millisecond)

    assert {:ok, %{consumers: made, refused: [late, untried], unread: [not_read], parking: nil}} =
             Streams.ensure(@conn, environment([]), deployments, c.settings, @now, within: 300)

    # The pass ends with the request under way at the time: never the 1,200 ms of all three. The
    # first begins at once; a slow machine may reach the time before it.
    assert System.monotonic_time(:millisecond) - started < 1_100
    assert made in 0..1

    assert length(
             Enum.filter(FakeJetStream.writes(account), &match?({:create_consumer, _, _}, &1))
           ) == made

    assert late == "the time a pass has run out, and the rest waits for the next pass"
    # None of the rest was tried, nor refused.
    assert untried == "#{3 - made} more consumers are not tried in this pass"

    assert not_read ==
             "the time a pass has run out before the operator read the durable consumers"
  end

  # #2297: a remembered floor past the stream's last message is of a stream since made again.
  test "takes nothing from a remembered floor past the stream's last message", c do
    payroll = Streams.consumer_name("payroll", @invoices, @books)
    ledger = Streams.consumer_name("office", @invoices, @ledger)

    stub =
      fn floor ->
        [parking, parked] = Parking.configs(1_073_741_824)

        FakeJetStream.stub(
          %{
            "billing" =>
              {stream("billing"),
               [
                 {ledger, consumer("office", @ledger, :recent)},
                 {payroll, consumer("payroll", @books, :recent)}
               ]},
            "EHOS_PARKING" => {parking, []},
            "EHOS_PARKED" => {parked, []}
          },
          messages: %{"EHOS_PARKED" => [copy(3, ledger)]},
          state: %{"billing" => at_limit()},
          consumer_info: %{{"billing", ledger} => %{"ack_floor" => %{"stream_seq" => 1_000}}},
          refuse: "$JS.API.CONSUMER.INFO.billing.#{payroll}"
        )

        floors = start_supervised!({Floors, name: nil}, id: floor)
        Floors.put(floors, "uid-1", %{payroll => floor})
        {requested(%{ledger: ledger}, "deliver", 3), floors}
      end

    deployments =
      with_payroll(%{
        deployments: [
          deployment("billing", publishes: [@invoices]),
          deployment("office", subscribes: %{@invoices => [@ledger]})
        ]
      })

    mock_keys_and_ca(c.keys)

    {environment, floors} = stub.(1_001)

    assert {:ok, %{parking: %{status: %{"handled" => [], "waiting" => [_]}}}} =
             Streams.ensure(@conn, environment, deployments, c.settings, @now, floors: floors)

    mock_keys_and_ca(c.keys)
    {environment, floors} = stub.(1_000)

    assert {:ok, %{parking: %{status: %{"handled" => ["r-1"]}}}} =
             Streams.ensure(@conn, environment, deployments, c.settings, @now, floors: floors)
  end

  # #2299: the first steps go through the streams in another order each pass, and only in the first
  # half of the pass: a NATS that answers each request slowly, with many streams, still has every
  # consumer made over a few passes.
  test "makes every consumer over a few passes, though NATS answers each request slowly", c do
    publishers = for n <- 1..6, do: "p#{n}"

    account =
      FakeJetStream.stub(Map.new(publishers, &{&1, {stream(&1), []}}),
        slow: {"$JS.API.", 40}
      )

    deployments =
      for(p <- publishers, do: deployment(p, publishes: ["#{p}.thing_done.v1"])) ++
        [
          deployment("office",
            subscribes:
              Map.new(publishers, &{"#{&1}.thing_done.v1", ["office.ledger:inbox:#{&1}"]})
          )
        ]

    held = fn ->
      account |> FakeJetStream.streams() |> Enum.flat_map(&Map.keys(elem(&1, 1).consumers))
    end

    passes =
      Enum.reduce_while(0..9, environment(publishers), fn pass, environment ->
        mock_keys_and_ca(c.keys)
        now = DateTime.add(@now, 30 * pass)

        {:ok, result} =
          Streams.ensure(@conn, environment, deployments, c.settings, now, within: 400)

        environment = put_in(environment["status"]["eventsAwaited"], result.awaited)
        if length(held.()) == 6, do: {:halt, pass + 1}, else: {:cont, environment}
      end)

    assert passes in 2..9
  end

  # A slow listing of consumers takes the first half of a pass; the checks of the streams' limits
  # go first on other passes.
  test "changes the limits of every stream over a few passes, though the listings are slow", c do
    publishers = for n <- 1..4, do: "p#{n}"
    old = &%{stream(&1) | "max_age" => 3_600 * 1_000_000_000, "max_bytes" => 8_388_608}

    account =
      FakeJetStream.stub(Map.new(publishers, &{&1, {old.(&1), []}}),
        slow: {"$JS.API.CONSUMER.LIST.", 150}
      )

    deployments = for p <- publishers, do: deployment(p, publishes: ["#{p}.thing_done.v1"])

    updated = fn ->
      for {:update_stream, %{"name" => name}} <- writes(account), uniq: true, do: name
    end

    passes =
      Enum.reduce_while(0..5, nil, fn pass, nil ->
        mock_keys_and_ca(c.keys)
        now = DateTime.add(@now, 30 * pass)

        {:ok, _result} =
          Streams.ensure(@conn, environment(publishers), deployments, c.settings, now,
            within: 600
          )

        if length(updated.()) == 4, do: {:halt, pass + 1}, else: {:cont, nil}
      end)

    assert passes in 1..5
  end

  test "lists no stream's consumers after half the pass, and keeps those it did not list in place",
       c do
    publishers = ["p1", "p2", "p3"]

    names =
      for p <- publishers,
          do: Streams.consumer_name("office", "#{p}.thing_done.v1", "office.ledger:inbox:#{p}")

    account =
      FakeJetStream.stub(
        Map.new(Enum.zip(publishers, names), fn {p, name} -> {p, {stream(p), [name]}} end),
        slow: {"$JS.API.CONSUMER.LIST.", 900}
      )

    deployments =
      for(p <- publishers, do: deployment(p, publishes: ["#{p}.thing_done.v1"])) ++
        [
          deployment("office",
            subscribes:
              Map.new(publishers, &{"#{&1}.thing_done.v1", ["office.ledger:inbox:#{&1}"]})
          )
        ]

    mock_keys_and_ca(c.keys)

    assert {:ok, %{in_place: in_place, delivery: delivery, unread: [unread], awaited: [awaited]}} =
             Streams.ensure(@conn, environment(publishers), deployments, c.settings, @now,
               within: 3_000
             )

    # Two listings of 900 ms begin in the first 1,500 ms; the third waits for the next pass, and
    # its consumer is waited for from now, until a pass lists it.
    assert Enum.sort(in_place) == Enum.sort(names)
    assert length(delivery) == 2

    assert unread ==
             "the operator did not list the durable consumers of 1 of 3 streams"

    assert awaited["since"] == "2026-11-28T12:00:00Z"
    assert awaited["consumer"] in names
    refute Enum.any?(delivery, &(&1.name == awaited["consumer"]))

    assert writes(account) == []
  end

  # #2299: the first half is of the time left once the streams are listed, so that a slow listing
  # of the streams leaves time to list the consumers of each.
  test "lists the consumers of every stream after a slow listing of the streams", c do
    name = Streams.consumer_name("office", @invoices, @ledger)

    FakeJetStream.stub(%{"billing" => {stream("billing"), [name]}},
      slow: {"$JS.API.STREAM.NAMES", 1_700}
    )

    mock_keys_and_ca(c.keys)

    assert {:ok, %{in_place: [^name], unread: [], awaited: []}} =
             Streams.ensure(
               @conn,
               environment(["billing"]),
               [
                 deployment("billing", publishes: [@invoices]),
                 deployment("office", subscribes: %{@invoices => [@ledger]})
               ],
               c.settings,
               @now,
               within: 3_000
             )
  end

  # #2299: a consumer the operator could not make at once starts minutes before the pass that
  # first wanted it, whenever it is made.
  test "makes a consumer late from minutes before the operator first wanted it", c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)
    account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}})
    mock_keys_and_ca(c.keys)

    environment =
      put_in(environment(["billing"])["status"]["eventsAwaited"], [
        %{"consumer" => ledger, "since" => "2026-11-28T11:40:00Z"}
      ])

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]})
    ]

    assert {:ok, %{awaited: []}} =
             Streams.ensure(@conn, environment, deployments, c.settings, @now)

    assert writes(account) == [
             {:create_consumer, "billing",
              Map.put(
                consumer("office", @ledger, :recent),
                "opt_start_time",
                "2026-11-28T11:35:00Z"
              )}
           ]
  end

  # #2316: a deployment written since the time was recorded may have lost the grant and got it
  # again; the consumer then starts from the pass, not from before the revocation.
  test "makes a consumer from minutes before the pass when its deployment was written since", c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)
    account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}})
    mock_keys_and_ca(c.keys)

    environment =
      put_in(environment(["billing"])["status"]["eventsAwaited"], [
        %{
          "consumer" => ledger,
          "since" => "2026-11-28T11:40:00Z",
          "deployment" => "office-uid",
          "generation" => 3
        }
      ])

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office",
        subscribes: %{@invoices => [@ledger]},
        uid: "office-uid",
        generation: 5
      )
    ]

    assert {:ok, %{awaited: []}} =
             Streams.ensure(@conn, environment, deployments, c.settings, @now)

    assert writes(account) == [
             {:create_consumer, "billing", consumer("office", @ledger, :recent)}
           ]
  end

  # #2413, D-226: a release raises the deployment's generation and keeps the grant; the consumer
  # that waits starts from the time its grant came in force, which the spec carries.
  test "makes a consumer late from its grant's time after a release", c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)
    account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}})
    mock_keys_and_ca(c.keys)

    environment =
      put_in(environment(["billing"])["status"]["eventsAwaited"], [
        %{
          "consumer" => ledger,
          "since" => "2026-11-28T11:40:00Z",
          "deployment" => "office-uid",
          "generation" => 3
        }
      ])

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office",
        subscribes: %{@invoices => [@ledger]},
        granted: %{@ledger => "2026-11-28T11:39:00Z"},
        uid: "office-uid",
        generation: 5
      )
    ]

    assert {:ok, %{awaited: []}} =
             Streams.ensure(@conn, environment, deployments, c.settings, @now)

    assert writes(account) == [
             {:create_consumer, "billing",
              consumer("office", @ledger, :recent)
              |> Map.put("opt_start_time", "2026-11-28T11:39:00Z")
              |> Map.put("metadata", %{"ehos_granted" => "2026-11-28T11:39:00Z"})}
           ]
  end

  # #2413, D-226: the grant was revoked and given again while no pass ran, so the consumer in
  # place was made under the earlier grant and holds what was published between.
  test "makes again a consumer an earlier grant made, from its grant's time", c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)

    held =
      consumer("office", @ledger, :recent)
      |> Map.put("opt_start_time", "2026-11-27T09:05:00Z")
      |> Map.put("metadata", %{"ehos_granted" => "2026-11-27T09:05:00Z"})

    account = FakeJetStream.stub(%{"billing" => {stream("billing"), [{ledger, held}]}})
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office",
        subscribes: %{@invoices => [@ledger]},
        granted: %{@ledger => "2026-11-28T11:50:00Z"}
      )
    ]

    assert {:ok, _result} =
             Streams.ensure(@conn, environment(["billing"]), deployments, c.settings, @now)

    assert writes(account) == [
             {:delete_consumer, "billing", ledger},
             {:create_consumer, "billing",
              consumer("office", @ledger, :recent)
              |> Map.put("opt_start_time", "2026-11-28T11:50:00Z")
              |> Map.put("metadata", %{"ehos_granted" => "2026-11-28T11:50:00Z"})}
           ]
  end

  # D-226: a consumer its grant made is kept, whatever its start; an operator that makes every
  # consumer with a grant's time again fails here.
  test "keeps a consumer whose metadata names its grant's time", c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)

    held =
      consumer("office", @ledger, :recent)
      |> Map.put("opt_start_time", "2026-11-28T11:45:00Z")
      |> Map.put("metadata", %{"ehos_granted" => "2026-11-28T11:50:00Z"})

    account = FakeJetStream.stub(%{"billing" => {stream("billing"), [{ledger, held}]}})
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office",
        subscribes: %{@invoices => [@ledger]},
        granted: %{@ledger => "2026-11-28T11:50:00Z"}
      )
    ]

    assert {:ok, _result} =
             Streams.ensure(@conn, environment(["billing"]), deployments, c.settings, @now)

    assert writes(account) == []
  end

  # #2413, D-226: a consumer made before grants had times is kept, and gets its grant's time, so
  # that a later grant can tell it apart.
  test "writes its grant's time into a consumer made before grants had times", c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)
    held = Map.put(consumer("office", @ledger, :recent), "opt_start_time", "2026-11-27T09:00:00Z")
    account = FakeJetStream.stub(%{"billing" => {stream("billing"), [{ledger, held}]}})
    mock_keys_and_ca(c.keys)

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office",
        subscribes: %{@invoices => [@ledger]},
        granted: %{@ledger => "2026-11-28T11:50:00Z"}
      )
    ]

    assert {:ok, _result} =
             Streams.ensure(@conn, environment(["billing"]), deployments, c.settings, @now)

    assert writes(account) == []

    assert Enum.filter(FakeJetStream.writes(account), &(elem(&1, 0) == :update_consumer)) == [
             {:update_consumer, "billing",
              Map.put(held, "metadata", %{"ehos_granted" => "2026-11-28T11:50:00Z"})}
           ]
  end

  describe "a consumer's grant's time (D-226)" do
    setup do
      %{
        ledger: Streams.consumer_name("office", @invoices, @ledger),
        audit: Streams.consumer_name("office", @invoices, @audit)
      }
    end

    test "keeps a consumer whose grant names a time before its metadata's, and says so", c do
      held = granted_consumer(@ledger, "2026-11-28T11:50:00Z")
      account = FakeJetStream.stub(%{"billing" => {stream("billing"), [{c.ledger, held}]}})
      mock_keys_and_ca(c.keys)

      assert {:ok, %{refused: [refused]}} =
               Streams.ensure(
                 @conn,
                 environment(["billing"]),
                 granted_deployments(%{@ledger => "2026-11-28T11:40:00Z"}),
                 c.settings,
                 @now
               )

      assert refused =~ "before the grant that made the consumer"
      assert writes(account) == []
      refute Enum.any?(FakeJetStream.writes(account), &match?({:update_consumer, _, _}, &1))
    end

    test "keeps a consumer whose metadata names its grant's time written another way", c do
      held = granted_consumer(@ledger, "2026-11-28T12:50:00+01:00")
      account = FakeJetStream.stub(%{"billing" => {stream("billing"), [{c.ledger, held}]}})
      mock_keys_and_ca(c.keys)

      assert {:ok, %{refused: []}} =
               Streams.ensure(
                 @conn,
                 environment(["billing"]),
                 granted_deployments(%{@ledger => "2026-11-28T11:50:00.000000Z"}),
                 c.settings,
                 @now
               )

      assert writes(account) == []
      refute Enum.any?(FakeJetStream.writes(account), &match?({:update_consumer, _, _}, &1))
    end

    test "refuses a grant's time it cannot read, and makes no consumer of it", c do
      account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}})
      mock_keys_and_ca(c.keys)

      deployments =
        granted_deployments(%{@ledger => "yesterday", @audit => "2026-11-28T11:50:00Z"})

      assert {:ok, %{refused: [refused]}} =
               Streams.ensure(@conn, environment(["billing"]), deployments, c.settings, @now)

      assert refused =~ "cannot read the time of the grant of the durable consumer #{c.ledger}"

      assert [{:create_consumer, "billing", %{"durable_name" => audit}}] = writes(account)
      assert audit == c.audit
    end

    test "keeps a consumer whose metadata it cannot read, and says so", c do
      held = granted_consumer(@ledger, "not a time")
      account = FakeJetStream.stub(%{"billing" => {stream("billing"), [{c.ledger, held}]}})
      mock_keys_and_ca(c.keys)

      assert {:ok, %{refused: [refused]}} =
               Streams.ensure(
                 @conn,
                 environment(["billing"]),
                 granted_deployments(%{@ledger => "2026-11-28T11:50:00Z"}),
                 c.settings,
                 @now
               )

      assert refused =~ "cannot read the time of the grant that made the durable consumer"
      assert writes(account) == []
      refute Enum.any?(FakeJetStream.writes(account), &match?({:update_consumer, _, _}, &1))
    end

    # The operator's clock is at 12:00:00: a minute ahead is taken, a second more is not.
    # D-228: the consumer an earlier grant made is made again at once, at the time ahead; the
    # consumer not in place waits, and both say the time is ahead.
    test "makes again at once a consumer an earlier grant made while its grant is ahead of its clock",
         c do
      held = granted_consumer(@ledger, "2026-11-28T11:00:00Z")
      account = FakeJetStream.stub(%{"billing" => {stream("billing"), [{c.ledger, held}]}})
      mock_keys_and_ca(c.keys)

      deployments =
        granted_deployments(%{
          @ledger => "2026-11-28T12:01:01Z",
          @audit => "2026-11-28T12:01:30Z"
        })

      assert {:ok, %{refused: refused}} =
               Streams.ensure(@conn, environment(["billing"]), deployments, c.settings, @now)

      assert length(refused) == 2
      assert Enum.all?(refused, &(&1 =~ "more than 1 minute after the clock of the operator"))

      assert writes(account) == [
               {:delete_consumer, "billing", c.ledger},
               {:create_consumer, "billing", granted_consumer(@ledger, "2026-11-28T12:01:01Z")}
             ]
    end

    test "keeps a consumer its own grant made while that grant is ahead of its clock", c do
      held = granted_consumer(@ledger, "2026-11-28T12:01:01Z")
      account = FakeJetStream.stub(%{"billing" => {stream("billing"), [{c.ledger, held}]}})
      mock_keys_and_ca(c.keys)
      deployments = granted_deployments(%{@ledger => "2026-11-28T12:01:01Z"})

      assert {:ok, %{refused: [refused]}} =
               Streams.ensure(@conn, environment(["billing"]), deployments, c.settings, @now)

      assert refused =~ "more than 1 minute after the clock of the operator"
      assert writes(account) == []
    end

    test "tells to delete a consumer a later grant made while the grant is ahead of its clock",
         c do
      held = granted_consumer(@ledger, "2026-11-28T12:05:00Z")
      account = FakeJetStream.stub(%{"billing" => {stream("billing"), [{c.ledger, held}]}})
      mock_keys_and_ca(c.keys)
      deployments = granted_deployments(%{@ledger => "2026-11-28T12:01:01Z"})

      assert {:ok, %{refused: [refused]}} =
               Streams.ensure(@conn, environment(["billing"]), deployments, c.settings, @now)

      assert refused =~ "before the grant that made the consumer"
      assert refused =~ "Delete the consumer"
      assert writes(account) == []
    end

    # #2474: the listing names a consumer an earlier grant made, of a stream gone before the pass
    # asks after it: the pass makes the stream again, and the consumer once, with all it holds.
    test "makes again no consumer of a stream it made again in the pass", c do
      held = granted_consumer(@ledger, "2026-11-28T10:00:00Z")
      account = FakeJetStream.stub(%{}, gone: %{"billing" => [{c.ledger, held}]})
      mock_keys_and_ca(c.keys)
      deployments = granted_deployments(%{@ledger => "2026-11-28T11:30:00Z"})

      assert {:ok, %{refused: []}} =
               Streams.ensure(@conn, environment(["billing"]), deployments, c.settings, @now)

      assert writes(account) == [
               {:create_stream, stream("billing")},
               {:create_consumer, "billing",
                Map.delete(held, "opt_start_time")
                |> Map.merge(%{
                  "deliver_policy" => "all",
                  "metadata" => %{"ehos_granted" => "2026-11-28T11:30:00Z"}
                })}
             ]
    end

    # #2474: the pass deleted the consumer to make it again, and NATS refused the new one; the read
    # of how consumers take their messages gets no answer, and counts no consumer it deleted.
    test "counts no consumer it deleted to make again and could not make", c do
      held = granted_consumer(@ledger, "2026-11-28T10:00:00Z")

      account =
        FakeJetStream.stub(%{"billing" => {stream("billing"), [{c.ledger, held}]}},
          refuse: "$JS.API.CONSUMER.CREATE",
          unanswered: "$JS.API.CONSUMER.INFO"
        )

      mock_keys_and_ca(c.keys)
      deployments = granted_deployments(%{@ledger => "2026-11-28T11:30:00Z"})

      assert {:ok, %{consumers: 0}} =
               Streams.ensure(@conn, environment(["billing"]), deployments, c.settings, @now)

      assert writes(account) == [{:delete_consumer, "billing", c.ledger}]
    end

    # #2474: NATS does not answer what the consumer takes; the pass made it again before it asked.
    test "makes again a consumer an earlier grant made before it reads how consumers take their messages",
         c do
      held = granted_consumer(@ledger, "2026-11-28T10:00:00Z")

      account =
        FakeJetStream.stub(%{"billing" => {stream("billing"), [{c.ledger, held}]}},
          unanswered: "$JS.API.CONSUMER.INFO"
        )

      mock_keys_and_ca(c.keys)

      assert {:ok, _result} =
               Streams.ensure(
                 @conn,
                 environment(["billing"]),
                 granted_deployments(%{@ledger => "2026-11-28T11:30:00Z"}),
                 c.settings,
                 @now
               )

      assert writes(account) == [
               {:delete_consumer, "billing", c.ledger},
               {:create_consumer, "billing", granted_consumer(@ledger, "2026-11-28T11:30:00Z")}
             ]
    end

    test "refuses a consumer NATS answers without its metadata, and does not delete it again",
         c do
      account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}}, no_metadata: true)
      mock_keys_and_ca(c.keys)
      mock_keys_and_ca(c.keys)
      deployments = granted_deployments(%{@ledger => "2026-11-28T11:50:00Z"})

      assert {:ok, %{refused: [made]}} =
               Streams.ensure(@conn, environment(["billing"]), deployments, c.settings, @now)

      assert made =~ "without its metadata"
      first = FakeJetStream.writes(account)

      assert {:ok, %{refused: [kept]}} =
               Streams.ensure(@conn, environment(["billing"]), deployments, c.settings, @now)

      assert kept =~ "NATS kept no metadata of the durable consumer #{c.ledger}"
      assert FakeJetStream.writes(account) == first
    end

    # The stream took message 5 at 11:00, under the grant revoked since, and the old consumer did
    # not take it by 12:00:30, after the pass began; the consumer's grant is in force again from
    # 11:30.
    test "purges a consumer's parked copies when it makes it again, and parks none from before its grant",
         c do
      [parking, parked] = Parking.configs(1_073_741_824)
      held = granted_consumer(@ledger, "2026-11-28T10:00:00Z")

      account =
        FakeJetStream.stub(
          %{
            "billing" => {stream("billing"), [{c.ledger, held}]},
            "EHOS_PARKING" => {parking, []},
            "EHOS_PARKED" => {parked, []}
          },
          messages: %{
            "billing" => [{5, @invoices, "{}", [{"Nats-Msg-Id", "event-5"}]}],
            "EHOS_PARKING" => [advisory(1, c.ledger, 5, "2026-11-28T12:00:30Z")],
            "EHOS_PARKED" => [copy(3, c.ledger)]
          }
        )

      mock_keys_and_ca(c.keys)

      assert {:ok, %{refused: [], parking: %{parked: [], status: status}}} =
               Streams.ensure(
                 @conn,
                 environment(["billing"]),
                 granted_deployments(%{@ledger => "2026-11-28T11:30:00Z"}),
                 c.settings,
                 @now
               )

      assert %{"readTo" => 1, "count" => 0, "messages" => [], "lost" => []} = status
      assert FakeJetStream.messages(account, "EHOS_PARKED") == []

      assert writes(account) == [
               {:purge_stream, "EHOS_PARKED", "$EHOS.PARKED.billing.#{c.ledger}"},
               {:delete_consumer, "billing", c.ledger},
               {:create_consumer, "billing", granted_consumer(@ledger, "2026-11-28T11:30:00Z")}
             ]
    end

    # The consumer NATS holds was made on 1 November, before grants had times, and its grant's
    # time is the one the upgrade wrote: it took message 5 itself, and did not take it by 11:40.
    test "parks a message from before its grant's time that the consumer it holds did not take",
         c do
      [parking, parked] = Parking.configs(1_073_741_824)

      FakeJetStream.stub(
        %{
          "billing" =>
            {stream("billing"), [{c.ledger, granted_consumer(@ledger, "2026-11-28T11:30:00Z")}]},
          "EHOS_PARKING" => {parking, []},
          "EHOS_PARKED" => {parked, []}
        },
        messages: %{
          "billing" => [{5, @invoices, "{}", [{"Nats-Msg-Id", "event-5"}]}],
          "EHOS_PARKING" => [advisory(1, c.ledger, 5, "2026-11-28T11:40:00Z")]
        },
        consumer_info: %{{"billing", c.ledger} => %{"created" => "2026-11-01T09:00:00Z"}}
      )

      mock_keys_and_ca(c.keys)

      assert {:ok, %{refused: [], parking: %{parked: [%{"id" => "event-5"}]}}} =
               Streams.ensure(
                 @conn,
                 environment(["billing"]),
                 granted_deployments(%{@ledger => "2026-11-28T11:30:00Z"}),
                 c.settings,
                 @now
               )
    end

    # NATS did not say when it made the consumer it holds: a message from before its grant's time
    # may be of a revoked grant, and is not parked.
    test "parks no message from before its grant's time for a consumer NATS gave no creation time of",
         c do
      [parking, parked] = Parking.configs(1_073_741_824)

      account =
        FakeJetStream.stub(
          %{
            "billing" =>
              {stream("billing"), [{c.ledger, granted_consumer(@ledger, "2026-11-28T11:30:00Z")}]},
            "EHOS_PARKING" => {parking, []},
            "EHOS_PARKED" => {parked, []}
          },
          messages: %{
            "billing" => [{5, @invoices, "{}", [{"Nats-Msg-Id", "event-5"}]}],
            "EHOS_PARKING" => [advisory(1, c.ledger, 5, "2026-11-28T11:40:00Z")]
          }
        )

      mock_keys_and_ca(c.keys)

      assert {:ok, %{refused: [], parking: %{parked: [], status: status}}} =
               Streams.ensure(
                 @conn,
                 environment(["billing"]),
                 granted_deployments(%{@ledger => "2026-11-28T11:30:00Z"}),
                 c.settings,
                 @now
               )

      assert %{"readTo" => 1, "lost" => []} = status
      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
    end

    # D-228: the pass makes the consumer again for its grant ahead of the clock, and then reads an
    # advisory the consumer before it gave of a message published before the grant: not parked.
    test "parks no message from before a grant ahead of its clock that the consumer before it took",
         c do
      [parking, parked] = Parking.configs(1_073_741_824)

      account =
        FakeJetStream.stub(
          %{
            "billing" =>
              {stream("billing"), [{c.ledger, granted_consumer(@ledger, "2026-11-28T10:30:00Z")}]},
            "EHOS_PARKING" => {parking, []},
            "EHOS_PARKED" => {parked, []}
          },
          messages: %{
            "billing" => [{5, @invoices, "{}", [{"Nats-Msg-Id", "event-5"}]}],
            "EHOS_PARKING" => [advisory(1, c.ledger, 5, "2026-11-28T11:40:00Z")]
          }
        )

      mock_keys_and_ca(c.keys)

      assert {:ok, %{refused: [ahead], parking: %{parked: []}}} =
               Streams.ensure(
                 @conn,
                 environment(["billing"]),
                 granted_deployments(%{@ledger => "2026-11-28T12:05:00Z"}),
                 c.settings,
                 @now
               )

      assert ahead =~ "more than 1 minute after the clock of the operator"
      assert {:delete_consumer, "billing", c.ledger} in writes(account)
      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
    end

    # #2531: an earlier pass made the consumer again at 10:59 for its grant of 12:05, ahead of the
    # clock, and the consumer did not take message 5, of 11:00. This pass did not list the stream,
    # so it does not know when NATS made the consumer: it stops at the advisory, which it neither
    # parks nor takes for one of an earlier grant.
    test "stops at what a consumer of a grant ahead of its clock did not take while it did not list the consumer",
         c do
      account =
        stub_ahead(c, refuse: "$JS.API.CONSUMER.LIST.billing")

      assert {:ok, %{parking: %{parked: [], status: status}}} =
               Streams.ensure(
                 @conn,
                 environment(["billing"]),
                 granted_deployments(%{@ledger => "2026-11-28T12:05:00Z"}),
                 c.settings,
                 @now
               )

      assert %{"readTo" => 0, "unknownSince" => "2026-11-28T12:00:00Z", "lost" => []} = status
      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
    end

    # #2531: passes stopped at the advisory since 11:57: this one, at 12:00, stops there too, and
    # keeps when the wait began.
    test "keeps stopping at what a consumer it did not list did not take for 5 minutes", c do
      account = stub_ahead(c, refuse: "$JS.API.CONSUMER.LIST.billing")
      environment = unknown_since(environment(["billing"]), "2026-11-28T11:57:00Z")

      assert {:ok, %{parking: %{parked: [], status: status}}} =
               Streams.ensure(
                 @conn,
                 environment,
                 granted_deployments(%{@ledger => "2026-11-28T12:05:00Z"}),
                 c.settings,
                 @now
               )

      assert %{"readTo" => 0, "unknownSince" => "2026-11-28T11:57:00Z", "lost" => []} = status
      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
    end

    # #2531: passes stopped at the advisories since 11:55, 5 minutes: this one counts both
    # messages of the consumer it did not list as lost, with why, and reads on, so that the
    # advisories after them are not held longer.
    test "counts as lost what a consumer it did not list for 5 minutes did not take", c do
      account =
        stub_ahead(c,
          refuse: "$JS.API.CONSUMER.LIST.billing",
          billing: [{6, @invoices, "{}", [{"Nats-Msg-Id", "event-6"}]}],
          parking: [advisory(2, c.ledger, 6, "2026-11-28T11:41:00Z")]
        )

      environment = unknown_since(environment(["billing"]), "2026-11-28T11:55:00Z")

      assert {:ok, %{parking: %{parked: [], status: status}}} =
               Streams.ensure(
                 @conn,
                 environment,
                 granted_deployments(%{@ledger => "2026-11-28T12:05:00Z"}),
                 c.settings,
                 @now
               )

      assert %{"readTo" => 2, "lost" => [five, six]} = status
      refute Map.has_key?(status, "unknownSince")
      assert FakeJetStream.messages(account, "EHOS_PARKED") == []

      assert five == %{
               "consumer" => c.ledger,
               "application" => "office",
               "event" => @invoices,
               "engineConsumer" => @ledger,
               "streamSequence" => 5,
               "id" => "event-5",
               "publishedAt" => "2026-11-28T11:00:00Z",
               "at" => "2026-11-28T12:00:00Z",
               "reason" =>
                 "The operator did not list the durable consumers of its stream for 5 minutes, " <>
                   "so it could not tell whether the consumer in place or one of an earlier grant " <>
                   "did not take the message. The message stays in the stream of its publisher " <>
                   "until the stream drops it."
             }

      assert %{"streamSequence" => 6, "id" => "event-6", "reason" => "The operator did not" <> _} =
               six
    end

    # #2531: the grant of 11:30 is not ahead, and message 5, of 11:00, is from before it: only
    # when NATS made the consumer tells whether the consumer took it, so the pass stops there too.
    test "stops at a message from before a grant that is not ahead while it did not list the consumer",
         c do
      stub_ahead(c, refuse: "$JS.API.CONSUMER.LIST.billing")

      assert {:ok, %{parking: %{parked: [], status: status}}} =
               Streams.ensure(
                 @conn,
                 environment(["billing"]),
                 granted_deployments(%{@ledger => "2026-11-28T11:30:00Z"}),
                 c.settings,
                 @now
               )

      assert %{"readTo" => 0, "unknownSince" => "2026-11-28T12:00:00Z", "lost" => []} = status
    end

    # #2659: passes stopped at an advisory since 11:55, and NATS dropped it and the one after it
    # before this pass: the read position jumps past them, and the wait at the advisory read next,
    # of the same unlisted consumer, begins now, so the message is not counted as lost at once.
    test "waits anew at what an unlisted consumer did not take after advisories NATS dropped unread",
         c do
      account = stub_ahead(c, refuse: "$JS.API.CONSUMER.LIST.billing", advisory: 3)
      environment = unknown_since(environment(["billing"]), "2026-11-28T11:55:00Z")

      assert {:ok, %{parking: %{parked: [], status: status}}} =
               Streams.ensure(
                 @conn,
                 environment,
                 granted_deployments(%{@ledger => "2026-11-28T12:05:00Z"}),
                 c.settings,
                 @now
               )

      assert %{
               "readTo" => 2,
               "unseen" => 2,
               "unknownSince" => "2026-11-28T12:00:00Z",
               "lost" => []
             } = status

      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
    end

    # #2659: passes stopped at an advisory since 11:55 of a stream of advisories made on
    # 1 November; the one this pass reads is not that stream, so it reads from its first advisory,
    # and the wait there begins now.
    test "waits anew at what an unlisted consumer did not take in a stream of advisories made again",
         c do
      stub_ahead(c, refuse: "$JS.API.CONSUMER.LIST.billing")

      environment =
        put_in(environment(["billing"]), ["status", "eventsParked"], %{
          "readTo" => 0,
          "advisoriesSince" => "2026-11-01T00:00:00Z",
          "unknownSince" => "2026-11-28T11:55:00Z"
        })

      assert {:ok, %{parking: %{parked: [], status: status}}} =
               Streams.ensure(
                 @conn,
                 environment,
                 granted_deployments(%{@ledger => "2026-11-28T12:05:00Z"}),
                 c.settings,
                 @now
               )

      assert %{"readTo" => 0, "unknownSince" => "2026-11-28T12:00:00Z", "lost" => []} = status
    end

    # #2659: passes stopped at advisory 5 since 11:55, under a status that recorded no creation
    # time of the stream of advisories, which now ends at 1, as one made again: the pass reads from
    # 1, and the wait there begins now.
    test "waits anew at what an unlisted consumer did not take when the advisories end before the position read",
         c do
      stub_ahead(c, refuse: "$JS.API.CONSUMER.LIST.billing")

      environment =
        put_in(environment(["billing"]), ["status", "eventsParked"], %{
          "readTo" => 5,
          "unknownSince" => "2026-11-28T11:55:00Z"
        })

      assert {:ok, %{parking: %{parked: [], status: status}}} =
               Streams.ensure(
                 @conn,
                 environment,
                 granted_deployments(%{@ledger => "2026-11-28T12:05:00Z"}),
                 c.settings,
                 @now
               )

      assert %{"readTo" => 0, "unknownSince" => "2026-11-28T12:00:00Z", "lost" => []} = status
    end

    # #2531: a pass that lists the consumer reads that NATS made it at 10:59, before message 5 and
    # the advisory: it parks the message.
    test "parks what a consumer of a grant ahead of its clock did not take once it lists the consumer",
         c do
      account = stub_ahead(c, [])

      assert {:ok, %{parking: %{parked: [%{"id" => "event-5"}], status: status}}} =
               Streams.ensure(
                 @conn,
                 environment(["billing"]),
                 granted_deployments(%{@ledger => "2026-11-28T12:05:00Z"}),
                 c.settings,
                 @now
               )

      assert %{"readTo" => 1, "lost" => []} = status
      assert [%{seq: 1}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    # #2531: the consumer of a grant ahead of the clock is not in place, as a pass saw its grant
    # revoked: the advisory is of a consumer of an earlier grant, and nothing is parked.
    test "parks no message for a consumer of a grant ahead of its clock that is not in place",
         c do
      [parking, parked] = Parking.configs(1_073_741_824)

      account =
        FakeJetStream.stub(
          %{
            "billing" => {stream("billing"), []},
            "EHOS_PARKING" => {parking, []},
            "EHOS_PARKED" => {parked, []}
          },
          messages: %{
            "billing" => [{5, @invoices, "{}", [{"Nats-Msg-Id", "event-5"}]}],
            "EHOS_PARKING" => [advisory(1, c.ledger, 5, "2026-11-28T11:40:00Z")]
          }
        )

      mock_keys_and_ca(c.keys)

      assert {:ok, %{parking: %{parked: [], status: status}}} =
               Streams.ensure(
                 @conn,
                 environment(["billing"]),
                 granted_deployments(%{@ledger => "2026-11-28T12:05:00Z"}),
                 c.settings,
                 @now
               )

      assert %{"readTo" => 1, "lost" => []} = status
      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
    end

    # The purge took copy 3 from between copies of another consumer, NATS then refused to delete
    # the consumer, and the pass parked message 5, of 11:00, under the grant of 10:30: the status
    # lists that copy, not the one purged.
    test "lists no copy it purged, also when NATS refuses to delete the consumer", c do
      [parking, parked] = Parking.configs(1_073_741_824)

      FakeJetStream.stub(
        %{
          "billing" =>
            {stream("billing"),
             [
               {c.ledger, granted_consumer(@ledger, "2026-11-28T10:00:00Z")},
               {c.audit, granted_consumer(@audit, "2026-11-28T10:00:00Z")}
             ]},
          "EHOS_PARKING" => {parking, []},
          "EHOS_PARKED" => {parked, []}
        },
        messages: %{
          "billing" => [{5, @invoices, "{}", [{"Nats-Msg-Id", "event-5"}]}],
          "EHOS_PARKING" => [advisory(1, c.ledger, 5, "2026-11-28T11:40:00Z")],
          "EHOS_PARKED" => [copy(2, c.audit), copy(3, c.ledger), copy(4, c.audit)]
        },
        refuse: "$JS.API.CONSUMER.DELETE.billing.#{c.ledger}"
      )

      mock_keys_and_ca(c.keys)

      listed =
        for {seq, consumer} <- [{2, c.audit}, {3, c.ledger}, {4, c.audit}],
            do: %{"sequence" => seq, "consumer" => consumer, "id" => "event-5"}

      environment =
        put_in(environment(["billing"]), ["status", "eventsParked"], %{"messages" => listed})

      deployments =
        granted_deployments(%{
          @ledger => "2026-11-28T10:30:00Z",
          @audit => "2026-11-28T10:00:00Z"
        })

      assert {:ok, %{refused: [_refused], parking: %{status: status}}} =
               Streams.ensure(@conn, environment, deployments, c.settings, @now)

      assert Enum.map(status["messages"], &{&1["sequence"], &1["consumer"]}) ==
               [{2, c.audit}, {4, c.audit}, {5, c.ledger}]
    end

    test "makes again the other consumers when NATS refuses to make one again", c do
      held = [
        {c.ledger, granted_consumer(@ledger, "2026-11-28T10:00:00Z")},
        {c.audit, granted_consumer(@audit, "2026-11-28T10:00:00Z")}
      ]

      account =
        FakeJetStream.stub(%{"billing" => {stream("billing"), held}},
          refuse: "$JS.API.CONSUMER.DELETE.billing.#{c.audit}"
        )

      mock_keys_and_ca(c.keys)

      deployments =
        granted_deployments(%{
          @ledger => "2026-11-28T11:30:00Z",
          @audit => "2026-11-28T11:30:00Z"
        })

      assert {:ok, %{refused: [refused]}} =
               Streams.ensure(@conn, environment(["billing"]), deployments, c.settings, @now)

      assert refused =~ "NATS did not delete the consumer #{c.audit}"

      assert writes(account) == [
               {:delete_consumer, "billing", c.ledger},
               {:create_consumer, "billing", granted_consumer(@ledger, "2026-11-28T11:30:00Z")}
             ]
    end

    # A pass whose write of the status failed made the stream and did not record it.
    test "gives a consumer on a stream it holds and did not record its grant's time", c do
      account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}})
      mock_keys_and_ca(c.keys)

      assert {:ok, %{refused: []}} =
               Streams.ensure(
                 @conn,
                 environment([]),
                 granted_deployments(%{@ledger => "2026-11-28T11:40:00Z"}),
                 c.settings,
                 @now
               )

      assert writes(account) == [
               {:create_consumer, "billing", granted_consumer(@ledger, "2026-11-28T11:40:00Z")}
             ]
    end

    test "gives a consumer on a stream it makes every message, and its grant's time", c do
      account = FakeJetStream.stub(%{})
      mock_keys_and_ca(c.keys)

      assert {:ok, %{refused: []}} =
               Streams.ensure(
                 @conn,
                 environment([]),
                 granted_deployments(%{@ledger => "2026-11-28T11:40:00Z"}),
                 c.settings,
                 @now
               )

      assert writes(account) == [
               {:create_stream, stream("billing")},
               {:create_consumer, "billing",
                Map.put(consumer("office", @ledger, "all"), "metadata", %{
                  "ehos_granted" => "2026-11-28T11:40:00Z"
                })}
             ]
    end
  end

  test "makes a consumer late from minutes before the time recorded for the same write", c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)
    account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}})
    mock_keys_and_ca(c.keys)

    environment =
      put_in(environment(["billing"])["status"]["eventsAwaited"], [
        %{
          "consumer" => ledger,
          "since" => "2026-11-28T11:40:00Z",
          "deployment" => "office-uid",
          "generation" => 4
        }
      ])

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]}, generation: 4)
    ]

    assert {:ok, %{awaited: []}} =
             Streams.ensure(@conn, environment, deployments, c.settings, @now)

    assert writes(account) == [
             {:create_consumer, "billing",
              Map.put(
                consumer("office", @ledger, :recent),
                "opt_start_time",
                "2026-11-28T11:35:00Z"
              )}
           ]
  end

  test "makes a consumer from minutes before the pass when its record names half a write", c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)
    account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}})
    mock_keys_and_ca(c.keys)

    environment =
      put_in(environment(["billing"])["status"]["eventsAwaited"], [
        %{"consumer" => ledger, "since" => "2026-11-28T11:40:00Z", "generation" => 1}
      ])

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]})
    ]

    assert {:ok, %{awaited: []}} =
             Streams.ensure(@conn, environment, deployments, c.settings, @now)

    assert writes(account) == [
             {:create_consumer, "billing", consumer("office", @ledger, :recent)}
           ]
  end

  test "makes a consumer two deployments of one application name once", c do
    account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}})
    mock_keys_and_ca(c.keys)

    other =
      put_in(
        deployment("office", subscribes: %{@invoices => [@ledger]}),
        ["metadata", "uid"],
        "other"
      )

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]}),
      other
    ]

    assert {:ok, %{consumers: 1}} =
             Streams.ensure(@conn, environment(["billing"]), deployments, c.settings, @now)

    assert writes(account) == [
             {:create_consumer, "billing", consumer("office", @ledger, :recent)}
           ]
  end

  test "records a time after the pass as the pass's second", c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)
    FakeJetStream.stub(%{"billing" => {stream("billing"), []}}, max_consumers: 0)
    mock_keys_and_ca(c.keys)

    environment =
      put_in(environment(["billing"])["status"]["eventsAwaited"], [
        %{"consumer" => ledger, "since" => "2026-11-28T13:00:00Z"}
      ])

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]})
    ]

    now = DateTime.add(@now, 500_000, :microsecond)

    assert {:ok, %{awaited: awaited}} =
             Streams.ensure(@conn, environment, deployments, c.settings, now)

    assert awaited == [
             %{
               "consumer" => ledger,
               "since" => "2026-11-28T12:00:00Z",
               "deployment" => "office-uid",
               "generation" => 1
             }
           ]
  end

  test "makes a consumer from minutes before the pass when its deployment was made again", c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)
    account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}})
    mock_keys_and_ca(c.keys)

    environment =
      put_in(environment(["billing"])["status"]["eventsAwaited"], [
        %{
          "consumer" => ledger,
          "since" => "2026-11-28T11:40:00Z",
          "deployment" => "office-uid",
          "generation" => 1
        }
      ])

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office",
        subscribes: %{@invoices => [@ledger]},
        uid: "office-uid-2",
        generation: 1
      )
    ]

    assert {:ok, %{awaited: []}} =
             Streams.ensure(@conn, environment, deployments, c.settings, @now)

    assert writes(account) == [
             {:create_consumer, "billing", consumer("office", @ledger, :recent)}
           ]
  end

  test "records with each time the deployment and its generation it waits for, and starts again",
       c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)
    audit = Streams.consumer_name("office", @invoices, @audit)
    FakeJetStream.stub(%{"billing" => {stream("billing"), []}}, max_consumers: 0)
    mock_keys_and_ca(c.keys)

    environment =
      put_in(environment(["billing"])["status"]["eventsAwaited"], [
        %{
          "consumer" => ledger,
          "since" => "2026-11-28T11:40:00Z",
          "deployment" => "office-uid",
          "generation" => 7
        },
        %{
          "consumer" => audit,
          "since" => "2026-11-28T11:30:00Z",
          "deployment" => "office-uid",
          "generation" => 6
        }
      ])

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office",
        subscribes: %{@invoices => [@ledger, @audit]},
        uid: "office-uid",
        generation: 7
      )
    ]

    assert {:ok, %{awaited: awaited}} =
             Streams.ensure(@conn, environment, deployments, c.settings, @now)

    assert Enum.sort_by(awaited, & &1["consumer"]) ==
             Enum.sort_by(
               [
                 %{
                   "consumer" => ledger,
                   "since" => "2026-11-28T11:40:00Z",
                   "deployment" => "office-uid",
                   "generation" => 7
                 },
                 %{
                   "consumer" => audit,
                   "since" => "2026-11-28T12:00:00Z",
                   "deployment" => "office-uid",
                   "generation" => 7
                 }
               ],
               & &1["consumer"]
             )
  end

  test "makes a consumer from minutes before the pass when the time recorded is after it", c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)
    account = FakeJetStream.stub(%{"billing" => {stream("billing"), []}})
    mock_keys_and_ca(c.keys)

    environment =
      put_in(environment(["billing"])["status"]["eventsAwaited"], [
        %{"consumer" => ledger, "since" => "2026-11-28T13:00:00Z"}
      ])

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger]})
    ]

    assert {:ok, %{awaited: []}} =
             Streams.ensure(@conn, environment, deployments, c.settings, @now)

    assert writes(account) == [
             {:create_consumer, "billing", consumer("office", @ledger, :recent)}
           ]
  end

  test "records since when it wants each consumer it did not make, and keeps the earlier time",
       c do
    ledger = Streams.consumer_name("office", @invoices, @ledger)
    audit = Streams.consumer_name("office", @invoices, @audit)
    FakeJetStream.stub(%{"billing" => {stream("billing"), []}}, max_consumers: 0)
    mock_keys_and_ca(c.keys)

    environment =
      put_in(environment(["billing"])["status"]["eventsAwaited"], [
        %{"consumer" => ledger, "since" => "2026-11-28T11:40:00Z"},
        %{"consumer" => "no-grant-names-it", "since" => "2026-11-28T11:00:00Z"}
      ])

    deployments = [
      deployment("billing", publishes: [@invoices]),
      deployment("office", subscribes: %{@invoices => [@ledger, @audit]})
    ]

    assert {:ok, %{awaited: awaited}} =
             Streams.ensure(@conn, environment, deployments, c.settings, @now)

    assert Enum.sort_by(awaited, & &1["consumer"]) ==
             Enum.sort_by(
               [
                 %{
                   "consumer" => ledger,
                   "since" => "2026-11-28T11:40:00Z",
                   "deployment" => "office-uid",
                   "generation" => 1
                 },
                 %{
                   "consumer" => audit,
                   "since" => "2026-11-28T12:00:00Z",
                   "deployment" => "office-uid",
                   "generation" => 1
                 }
               ],
               & &1["consumer"]
             )
  end

  describe "parking what a subscriber does not take (D-216)" do
    setup c do
      mock_keys_and_ca(c.keys)
      ledger = Streams.consumer_name("office", @invoices, @ledger)

      deployments = [
        deployment("billing", publishes: [@invoices]),
        deployment("office", subscribes: %{@invoices => [@ledger]})
      ]

      %{ledger: ledger, deployments: deployments}
    end

    test "makes the streams that park, beside the publishers'", c do
      account = FakeJetStream.stub(%{})

      assert {:ok, %{parking: %{status: status}}} =
               parked(c, environment([]), c.deployments)

      assert [{:create_stream, %{"name" => "billing"}}, parking, parked | _] =
               FakeJetStream.writes(account)

      assert parking ==
               {:create_stream,
                %{
                  "name" => "EHOS_PARKING",
                  "subjects" => [
                    "$JS.EVENT.ADVISORY.CONSUMER.MAX_DELIVERIES.>",
                    "$JS.EVENT.ADVISORY.CONSUMER.MSG_TERMINATED.>"
                  ],
                  "retention" => "limits",
                  "storage" => "file",
                  "discard" => "old",
                  "max_msgs" => 10_000,
                  "max_bytes" => 4_194_304,
                  "num_replicas" => 1
                }}

      assert parked ==
               {:create_stream,
                %{
                  "name" => "EHOS_PARKED",
                  "subjects" => ["$EHOS.PARKED.>"],
                  "retention" => "limits",
                  "storage" => "file",
                  "discard" => "new",
                  "max_bytes" => 1_073_741_824,
                  "max_msgs" => -1,
                  "num_replicas" => 1
                }}

      assert %{"advisoriesSince" => "2026-11-28T12:00:00." <> _} = status

      assert Map.delete(status, "advisoriesSince") == %{
               "readTo" => 0,
               "unseen" => 0,
               "full" => false,
               "count" => 0,
               "counts" => [],
               "messages" => [],
               "lost" => [],
               "handled" => [],
               "waiting" => []
             }

      assert_received {:connected_as, jwt}
      assert {:ok, claims} = NatsJwt.verify(jwt)

      assert claims["nats"]["pub"]["allow"] ==
               ["$JS.API.>", "$EHOS.PARKED.>", "#{@invoices}.again.*"]
    end

    test "changes a consumer made before to ten deliveries, and keeps where it starts", c do
      held = %{
        "durable_name" => c.ledger,
        "filter_subject" => @invoices,
        "ack_policy" => "explicit",
        "ack_wait" => 30_000_000_000,
        "max_ack_pending" => 1_000,
        "max_deliver" => -1,
        "replay_policy" => "instant",
        "deliver_policy" => "by_start_time",
        "opt_start_time" => "2026-11-01T00:00:00Z"
      }

      account = FakeJetStream.stub(%{"billing" => {stream("billing"), [{c.ledger, held}]}})

      assert {:ok, _result} = parked(c, environment(["billing"]), c.deployments)

      assert {:update_consumer, "billing", config} =
               Enum.find(FakeJetStream.writes(account), &(elem(&1, 0) == :update_consumer))

      assert config ==
               consumer("office", @ledger, :recent)
               |> Map.put("opt_start_time", "2026-11-01T00:00:00Z")
    end

    test "copies a message JetStream stopped delivering, and lists it", c do
      account = stub_parking(c, parking: [advisory(1, c.ledger, 5)])

      assert {:ok, %{parking: parking, refused: []}} =
               parked(c, environment(["billing"]), c.deployments)

      [copy] = FakeJetStream.messages(account, "EHOS_PARKED")
      assert copy.subject == "$EHOS.PARKED.billing.#{c.ledger}"
      assert copy.data == ~s({"invoice_id":"inv-5"})

      assert copy.headers == [
               {"Ehos-Key", "key-5"},
               {"Ehos-Correlation-Id", "run-5"},
               {"Nats-Msg-Id", "billing.5.#{c.ledger}.2026-11-28T11:00:00.123456789Z"},
               {"Ehos-Parked-Id", "event-5"},
               {"Ehos-Parked-Published-At", "2026-11-28T11:00:00.123456789Z"},
               {"Ehos-Parked-At", "2026-11-28T12:00:00Z"},
               {"Ehos-Parked-Deliveries", "10"},
               {"Ehos-Parked-Application", "office"},
               {"Ehos-Parked-Event", @invoices},
               {"Ehos-Parked-Engine-Consumer", @ledger}
             ]

      entry = %{
        "sequence" => 1,
        "consumer" => c.ledger,
        "application" => "office",
        "event" => @invoices,
        "engineConsumer" => @ledger,
        "id" => "event-5",
        "publishedAt" => "2026-11-28T11:00:00Z",
        "parkedAt" => "2026-11-28T12:00:00Z",
        "deliveries" => 10
      }

      assert parking.parked == [entry]
      assert %{"readTo" => 1, "count" => 1, "messages" => [^entry]} = parking.status
    end

    test "records as lost a message its stream no longer holds, and one it never saw", c do
      stub_parking(c, parking: [advisory(4, c.ledger, 99)])
      environment = put_in(environment(["billing"]), ["status", "eventsParked"], %{"readTo" => 1})

      assert {:ok, %{parking: %{status: status, parked: []}}} =
               parked(c, environment, c.deployments)

      assert %{"readTo" => 4, "unseen" => 2, "count" => 0} = status

      assert status["lost"] == [
               %{
                 "consumer" => c.ledger,
                 "application" => "office",
                 "event" => @invoices,
                 "engineConsumer" => @ledger,
                 "streamSequence" => 99,
                 "at" => "2026-11-28T12:00:00Z"
               }
             ]
    end

    test "stops at an advisory when the parked messages fill their stream", c do
      account = stub_parking(c, parking: [advisory(1, c.ledger, 5)], full: "EHOS_PARKED")

      assert {:ok, %{parking: %{status: status}, refused: [refusal]}} =
               parked(c, environment(["billing"]), c.deployments)

      assert refusal =~ "maximum bytes exceeded"
      assert %{"readTo" => 0, "full" => true, "count" => 0} = status
      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
    end

    # #2124: a copy NATS can never keep does not hold up the advisories after it.
    test "records as lost a message too large to park, with why, and parks the next", c do
      large = {6, @invoices, String.duplicate("x", 2_048), [{"Nats-Msg-Id", "event-6"}]}

      account =
        stub_parking(c,
          billing: [large],
          parking: [advisory(1, c.ledger, 6), advisory(2, c.ledger, 5)],
          max_payload: 1_024
        )

      # The lost entry says it; the streams are made, and nothing waits.
      assert {:ok, %{parking: %{status: status}, refused: []}} =
               parked(c, environment(["billing"]), c.deployments)

      assert %{"readTo" => 2, "full" => false, "count" => 1} = status

      assert status["lost"] == [
               %{
                 "consumer" => c.ledger,
                 "application" => "office",
                 "event" => @invoices,
                 "engineConsumer" => @ledger,
                 "streamSequence" => 6,
                 "at" => "2026-11-28T12:00:00Z",
                 "reason" => "the message is larger than NATS takes"
               }
             ]

      assert [%{data: ~s({"invoice_id":"inv-5"})}] =
               FakeJetStream.messages(account, "EHOS_PARKED")
    end

    # #2122: one consumer with many parked messages does not hide another's from the list.
    test "lists the oldest parked messages of each consumer in turn, 100 in all", c do
      many = for seq <- 1..150, do: copy(seq, c.ledger)
      few = for seq <- 151..153, do: copy(seq, "payroll_sother")
      stub_parking(c, parked: many ++ few)

      # The last pass listed the 100 oldest of the environment, all of one consumer.
      listed = for seq <- 1..100, do: %{"sequence" => seq, "consumer" => c.ledger}

      environment =
        put_in(environment(["billing"]), ["status", "eventsParked"], %{"messages" => listed})

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)

      assert status["count"] == 153

      # #2289: and how many each application's consumers have, so that a person sees the count of theirs.
      assert status["counts"] == [
               %{"application" => "office", "count" => 150},
               %{"application" => "payroll", "count" => 3}
             ]

      assert Enum.map(status["messages"], &{&1["consumer"], &1["sequence"]}) ==
               Enum.map(1..97, &{c.ledger, &1}) ++ Enum.map(151..153, &{"payroll_sother", &1})
    end

    # #2167: past 100 consumers with parked messages, the turn moves on with each pass, so the
    # consumers past the 100th get their rows too.
    test "starts the turn one consumer later each pass when more than 100 have parked messages",
         c do
      names = for n <- 1..102, do: "office_sc" <> String.pad_leading("#{n}", 3, "0")

      stub_parking(c,
        parked: names |> Enum.with_index(1) |> Enum.map(fn {name, seq} -> copy(seq, name) end)
      )

      listed =
        for pass <- 0..2 do
          # The describe's setup stubbed the first pass's reads.
          if pass > 0, do: mock_keys_and_ca(c.keys)
          now = DateTime.add(@now, 30 * pass)

          assert {:ok, %{parking: %{status: status}}} =
                   Streams.ensure(@conn, environment(["billing"]), c.deployments, c.settings, now)

          assert length(status["messages"]) == 100
          MapSet.new(status["messages"], & &1["consumer"])
        end

      # One consumer leaves the list and one comes in on each pass; over three, each had a row.
      assert [first, second, third] = listed
      assert MapSet.size(MapSet.difference(second, first)) == 1
      assert MapSet.size(MapSet.difference(third, second)) == 1
      assert Enum.reduce(listed, &MapSet.union/2) == MapSet.new(names)
    end

    # #2289: an operator that never counted leaves the counts out, so that the console counts the
    # messages listed, not none.
    test "counts no application's messages before a pass reaches the list", c do
      stub_parking(c,
        parked: [copy(3, c.ledger)],
        unanswered: "$JS.API.STREAM.MSG.GET.EHOS_PARKED"
      )

      environment =
        environment(["billing"])
        |> put_in(["spec", "eventsParkedRequests"], [
          %{"id" => "r-0", "action" => "drop", "consumer" => c.ledger, "sequence" => 3}
        ])
        |> put_in(["status", "eventsParked"], %{"count" => 1})

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)
      assert status["count"] == 1
      refute Map.has_key?(status, "counts")
    end

    test "keeps the list of the last pass when NATS does not answer while it lists", c do
      parked = for seq <- 1..3, do: copy(seq, c.ledger)
      stub_parking(c, parked: parked, unanswered: "$JS.API.STREAM.MSG.GET.EHOS_PARKED")
      listed = [%{"sequence" => 1, "consumer" => c.ledger}]

      environment =
        put_in(environment(["billing"]), ["status", "eventsParked"], %{"messages" => listed})

      assert {:ok, %{parking: %{status: status}, refused: [refusal]}} =
               parked(c, environment, c.deployments)

      assert refusal == "NATS did not answer within 5 seconds"
      assert %{"count" => 3, "messages" => ^listed} = status
    end

    test "leaves out an advisory of a consumer no grant names", c do
      account = stub_parking(c, parking: [advisory(1, "office_sgone", 5)])

      assert {:ok, %{parking: %{status: %{"readTo" => 1, "count" => 0}}}} =
               parked(c, environment(["billing"]), c.deployments)

      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
    end

    test "delivers a parked message again to its consumer alone, with its id apart from JetStream's",
         c do
      account = stub_parking(c, parked: [copy(3, c.ledger)])

      environment =
        environment(["billing"])
        |> put_in(["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "deliver", "consumer" => c.ledger, "sequence" => 3}
        ])
        |> put_in(["status", "eventsParked"], %{"messages" => [%{"sequence" => 3}]})

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)

      assert %{"handled" => ["r-1"], "messages" => [], "count" => 0} = status
      assert FakeJetStream.messages(account, "EHOS_PARKED") == []

      again = "#{@invoices}.again.#{c.ledger}"

      assert [%{seq: 5}, %{subject: ^again, headers: headers}] =
               FakeJetStream.messages(account, "billing")

      # A stream drops a message with an id it saw in its last 2 minutes: the message's id goes
      # apart, and JetStream's is this copy's.
      assert headers == [
               {"Ehos-Key", "key-5"},
               {"Ehos-Correlation-Id", "run-5"},
               {"Ehos-Parked-Id", "event-5"},
               {"Nats-Msg-Id", "EHOS_PARKED.3.#{c.ledger}.2026-11-28T11:00:00.123456789Z"}
             ]
    end

    # #2476: the consumer's grant is in force from 11:30, and NATS made the consumer in place at
    # 11:10. Copy 3, which NATS kept at 11:00, is of a message published at 10:50, under a grant
    # revoked since; copy 4 of one published at 11:45.
    test "delivers again no copy of a message published before its consumer's grant", c do
      account =
        stub_parking(c,
          parked: [
            published_copy(3, c.ledger, "2026-11-28T10:50:00Z"),
            published_copy(4, c.ledger, "2026-11-28T11:45:00Z")
          ],
          consumer_info: %{{"billing", c.ledger} => %{"created" => "2026-11-28T11:10:00Z"}}
        )

      environment =
        environment(["billing"])
        |> put_in(["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "deliver", "consumer" => c.ledger, "sequence" => 3},
          %{"id" => "r-2", "action" => "deliver", "consumer" => c.ledger, "sequence" => 4}
        ])
        |> put_in(["status", "eventsParked"], %{
          "messages" => [%{"sequence" => 3}, %{"sequence" => 4}]
        })

      deployments = granted_deployments(%{@ledger => "2026-11-28T11:30:00Z"})
      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, deployments)

      assert %{"handled" => ["r-2"], "waiting" => [waiting]} = status
      assert %{"id" => "r-1", "reason" => reason, "sequence" => 3} = waiting
      assert reason =~ "published before the grant of the consumer"
      assert [%{seq: 3}] = FakeJetStream.messages(account, "EHOS_PARKED")

      again = "#{@invoices}.again.#{c.ledger}"
      assert [%{seq: 5}, %{subject: ^again}] = FakeJetStream.messages(account, "billing")
    end

    # #2476: NATS answers no creation time of the consumer, so a copy from before its grant waits.
    test "delivers again no copy from before its grant while it does not know the consumer's",
         c do
      account =
        stub_parking(c, parked: [published_copy(3, c.ledger, "2026-11-28T10:50:00Z")])

      deployments = granted_deployments(%{@ledger => "2026-11-28T11:30:00Z"})

      assert {:ok, %{parking: %{status: %{"waiting" => [%{"reason" => reason}]}}}} =
               parked(c, requested(c, "deliver", 3), deployments)

      assert reason =~ "does not know yet"
      assert [%{seq: 3}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    # #2476: a grant more than 1 minute ahead of the operator's clock: its time is refused, and a
    # copy waits whenever its message was published.
    test "delivers again no copy while it refuses the grant's time", c do
      account =
        stub_parking(c, parked: [published_copy(3, c.ledger, "2026-11-28T12:30:00Z")])

      deployments = granted_deployments(%{@ledger => "2026-11-28T12:01:01Z"})

      assert {:ok, %{parking: %{status: %{"waiting" => [%{"reason" => reason}]}}}} =
               parked(c, requested(c, "deliver", 3), deployments)

      assert reason =~ "does not know yet"
      assert [%{seq: 3}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    # #2476: NATS made the consumer in place at 10:00, before its grant of 11:30 had a time: copy 3,
    # parked at 12:00, is its own, of a message it took before its grant's time.
    test "delivers again a copy from before its grant that the consumer in place parked", c do
      account =
        stub_parking(c,
          parked: [published_copy(3, c.ledger, "2026-11-28T11:00:00Z")],
          consumer_info: %{{"billing", c.ledger} => %{"created" => "2026-11-28T10:00:00Z"}}
        )

      deployments = granted_deployments(%{@ledger => "2026-11-28T11:30:00Z"})

      assert {:ok, %{parking: %{status: %{"handled" => ["r-1"]}}}} =
               parked(c, requested(c, "deliver", 3), deployments)

      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
    end

    # D-218: a stream at its size limit takes a copy into the room of what its consumers took.
    test "delivers again into the room of the messages every consumer of the stream took", c do
      account =
        stub_parking(c,
          parked: [copy(3, c.ledger)],
          state: %{"billing" => at_limit()},
          consumer_info: %{{"billing", c.ledger} => %{"ack_floor" => %{"stream_seq" => 500}}}
        )

      environment = requested(c, "deliver", 3)

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)

      assert %{"handled" => ["r-1"], "waiting" => []} = status
      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
    end

    test "keeps a request to deliver again that does not fit the room of its stream, and says why",
         c do
      account =
        stub_parking(c,
          parked: [copy(3, c.ledger)],
          state: %{"billing" => at_limit()},
          consumer_info: %{{"billing", c.ledger} => %{"ack_floor" => %{"stream_seq" => 0}}}
        )

      # Why the last pass said it waits is replaced by why it waits now.
      environment =
        put_in(requested(c, "deliver", 3), ["status", "eventsParked", "waiting"], [
          %{"id" => "r-1", "reason" => "an earlier reason"}
        ])

      assert {:ok, %{parking: %{status: status}, refused: []}} =
               parked(c, environment, c.deployments)

      assert status["handled"] == []

      assert status["waiting"] == [
               %{
                 "id" => "r-1",
                 "reason" => @no_room
               }
             ]

      assert [%{seq: 3}] = FakeJetStream.messages(account, "EHOS_PARKED")
      assert [%{seq: 5}] = FakeJetStream.messages(account, "billing")
    end

    # #2302: a pass that stops before a request keeps why the last pass said it waits; one no
    # longer asked for is not kept.
    test "keeps why a request waits when the pass stops before it", c do
      stub_parking(c,
        parked: [copy(3, c.ledger), copy(4, c.ledger)],
        unanswered: "$JS.API.STREAM.MSG.GET.EHOS_PARKED"
      )

      environment =
        requested(c, "deliver", 3)
        |> update_in(["spec", "eventsParkedRequests"], fn [deliver] ->
          [%{"id" => "r-0", "action" => "drop", "consumer" => c.ledger, "sequence" => 4}, deliver]
        end)
        |> put_in(["status", "eventsParked", "waiting"], [
          %{"id" => "r-1", "reason" => @no_room},
          %{"id" => "r-gone", "reason" => @no_room}
        ])

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)

      assert status["handled"] == []
      assert status["waiting"] == [%{"id" => "r-1", "reason" => @no_room}]
    end

    test "keeps why a request waits when NATS does not answer the request itself", c do
      stub_parking(c,
        parked: [copy(3, c.ledger)],
        state: %{"billing" => at_limit()},
        consumer_info: %{{"billing", c.ledger} => %{"ack_floor" => %{"stream_seq" => 0}}},
        unanswered: "$JS.API.STREAM.MSG.GET.EHOS_PARKED"
      )

      environment =
        put_in(requested(c, "deliver", 3), ["status", "eventsParked", "waiting"], [
          %{"id" => "r-1", "reason" => @no_room}
        ])

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)
      assert status["waiting"] == [%{"id" => "r-1", "reason" => @no_room}]
    end

    # D-218: another subscriber of the publisher that took nothing keeps every message it has not
    # taken, though the requesting consumer took them.
    test "keeps a request to deliver again while another subscriber of the stream is behind", c do
      payroll = Streams.consumer_name("payroll", @invoices, @books)

      stub_parking(c,
        parked: [copy(3, c.ledger)],
        consumers: [{payroll, consumer("payroll", @books, :recent)}],
        state: %{"billing" => at_limit()},
        consumer_info: %{
          {"billing", c.ledger} => %{"ack_floor" => %{"stream_seq" => 1_000}},
          {"billing", payroll} => %{"ack_floor" => %{"stream_seq" => 0}}
        }
      )

      assert {:ok, %{parking: %{status: status}}} =
               parked(c, requested(c, "deliver", 3), with_payroll(c))

      assert %{"handled" => [], "waiting" => [%{"id" => "r-1", "reason" => @no_room}]} = status
    end

    # A subscriber a grant names that NATS said nothing of may have taken nothing.
    test "takes only the free bytes for a stream with a consumer NATS did not give", c do
      payroll = Streams.consumer_name("payroll", @invoices, @books)

      stub_parking(c,
        parked: [copy(3, c.ledger)],
        consumers: [{payroll, consumer("payroll", @books, :recent)}],
        state: %{"billing" => at_limit()},
        consumer_info: %{
          {"billing", c.ledger} => %{"ack_floor" => %{"stream_seq" => 1_000}},
          {"billing", payroll} => :gone
        }
      )

      assert {:ok, %{parking: %{status: status}}} =
               parked(c, requested(c, "deliver", 3), with_payroll(c))

      assert %{"handled" => [], "waiting" => [%{"id" => "r-1", "reason" => @no_room}]} = status
    end

    # #2297: a subscriber the pass did not read keeps what it acknowledged when this operator last
    # read it, which is never more than it has acknowledged now.
    test "takes the room of a subscriber the pass did not read from what it acknowledged before",
         c do
      payroll = Streams.consumer_name("payroll", @invoices, @books)
      floors = start_supervised!({Floors, name: nil})
      read = %{"ack_floor" => %{"stream_seq" => 1_000}}

      # The first pass reads both subscribers, and has nothing to deliver again.
      stub_parking(c,
        consumers: [{payroll, consumer("payroll", @books, :recent)}],
        state: %{"billing" => at_limit()},
        consumer_info: %{{"billing", c.ledger} => read, {"billing", payroll} => read}
      )

      assert {:ok, _result} = parked(c, environment(["billing"]), with_payroll(c), floors)
      mock_keys_and_ca(c.keys)

      account =
        stub_parking(c,
          parked: [copy(3, c.ledger)],
          consumers: [{payroll, consumer("payroll", @books, :recent)}],
          state: %{"billing" => at_limit()},
          consumer_info: %{{"billing", c.ledger} => read},
          refuse: "$JS.API.CONSUMER.INFO.billing.#{payroll}"
        )

      assert {:ok, %{parking: %{status: status}}} =
               parked(c, requested(c, "deliver", 3), with_payroll(c), floors)

      assert %{"handled" => ["r-1"], "waiting" => []} = status
      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
    end

    # #2347: a copy published before a restart, whose delete failed, takes room as one not
    # published: with no floor remembered, it waits while its stream has none. Once it has room,
    # NATS takes it again as new past its window for repeats, and the subscriber's inbox drops the
    # repeat by its event's id.
    test "keeps a copy published before a restart that was not deleted while its stream has no room",
         c do
      payroll = Streams.consumer_name("payroll", @invoices, @books)
      again = "#{@invoices}.again.#{c.ledger}"

      published =
        {6, again, ~s({"invoice_id":"inv-5"}),
         [
           {"Nats-Msg-Id", "EHOS_PARKED.3.#{c.ledger}.2026-11-28T11:00:00.123456789Z"},
           {"Ehos-Parked-Id", "event-5"}
         ]}

      account =
        stub_parking(c,
          parked: [copy(3, c.ledger)],
          billing: [published],
          consumers: [{payroll, consumer("payroll", @books, :recent)}],
          state: %{"billing" => at_limit()},
          consumer_info: %{{"billing", c.ledger} => %{"ack_floor" => %{"stream_seq" => 1_000}}},
          refuse: "$JS.API.CONSUMER.INFO.billing.#{payroll}"
        )

      floors = start_supervised!({Floors, name: nil})

      assert {:ok, %{parking: %{status: status}}} =
               parked(c, requested(c, "deliver", 3), with_payroll(c), floors)

      assert %{"handled" => [], "waiting" => [%{"id" => "r-1", "reason" => @no_room}]} = status
      assert [%{seq: 3}] = FakeJetStream.messages(account, "EHOS_PARKED")
      assert [%{seq: 5}, %{seq: 6}] = FakeJetStream.messages(account, "billing")
    end

    # #2300: the status's record can be of a consumer made again in a pass whose status was not
    # written, or of the consumers before a restore of NATS: it counts for nothing.
    test "takes nothing from a floor the status records that this operator did not read", c do
      payroll = Streams.consumer_name("payroll", @invoices, @books)

      stub_parking(c,
        parked: [copy(3, c.ledger)],
        consumers: [{payroll, consumer("payroll", @books, :recent)}],
        state: %{"billing" => at_limit()},
        consumer_info: %{{"billing", c.ledger} => %{"ack_floor" => %{"stream_seq" => 1_000}}},
        refuse: "$JS.API.CONSUMER.INFO.billing.#{payroll}"
      )

      environment =
        requested(c, "deliver", 3)
        |> put_in(["status", "eventsDelivery"], [%{"consumer" => payroll, "floor" => 1_000}])

      assert {:ok, %{parking: %{status: status}}} =
               parked(c, environment, with_payroll(c), start_supervised!({Floors, name: nil}))

      assert %{"handled" => [], "waiting" => [%{"id" => "r-1", "reason" => @no_room}]} = status
    end

    # #2300: a consumer a pass made is another, also when that pass's status was not written.
    test "forgets what it read of a subscriber a later pass made again", c do
      payroll = Streams.consumer_name("payroll", @invoices, @books)
      floors = start_supervised!({Floors, name: nil})
      Floors.put(floors, "uid-1", %{payroll => 1_000})

      # NATS lost the subscriber's consumer: the pass makes it again, and does not read it.
      stub_parking(c,
        state: %{"billing" => at_limit()},
        refuse: "$JS.API.CONSUMER.INFO.billing.#{payroll}"
      )

      assert {:ok, %{consumers: 2}} = parked(c, environment(["billing"]), with_payroll(c), floors)

      refute Map.has_key?(Floors.read(floors, "uid-1"), payroll)
    end

    # What this operator read of a subscriber the pass made again is another consumer's.
    test "takes nothing from what it read of a subscriber the pass made", c do
      payroll = Streams.consumer_name("payroll", @invoices, @books)
      floors = start_supervised!({Floors, name: nil})
      Floors.put(floors, "uid-1", %{payroll => 1_000})

      stub_parking(c,
        parked: [copy(3, c.ledger)],
        state: %{"billing" => at_limit()},
        consumer_info: %{{"billing", c.ledger} => %{"ack_floor" => %{"stream_seq" => 1_000}}},
        refuse: "$JS.API.CONSUMER.INFO.billing.#{payroll}"
      )

      assert {:ok, %{parking: %{status: status}}} =
               parked(c, requested(c, "deliver", 3), with_payroll(c), floors)

      assert %{"handled" => [], "waiting" => [%{"id" => "r-1", "reason" => @no_room}]} = status
    end

    # #2300: NATS may make a consumer and its answer not come; the floor goes before the request.
    test "forgets what it read of a subscriber whose making NATS did not answer", c do
      payroll = Streams.consumer_name("payroll", @invoices, @books)
      floors = start_supervised!({Floors, name: nil})
      Floors.put(floors, "uid-1", %{payroll => 1_000, c.ledger => 7})

      stub_parking(c, unanswered: "$JS.API.CONSUMER.CREATE.billing.#{payroll}")
      assert {:ok, _result} = parked(c, environment(["billing"]), with_payroll(c), floors)
      assert Floors.read(floors, "uid-1") == %{c.ledger => 7}
    end

    # #2300: a pass that does not list a stream's consumers reads them on a later pass, and its
    # floors count until then.
    test "keeps what it read of the subscribers of a stream whose consumers it did not list", c do
      payroll = Streams.consumer_name("payroll", @invoices, @books)
      floors = start_supervised!({Floors, name: nil})
      Floors.put(floors, "uid-1", %{payroll => 1_000, c.ledger => 7})

      stub_parking(c,
        consumers: [{payroll, consumer("payroll", @books, :recent)}],
        refuse: "$JS.API.CONSUMER.LIST.billing"
      )

      assert {:ok, _result} = parked(c, environment(["billing"]), with_payroll(c), floors)
      assert Floors.read(floors, "uid-1") == %{payroll => 1_000, c.ledger => 7}
    end

    # #2287's review: one request to deliver again or drop all of a consumer's copies does not
    # hold the pass past its time either; it stays for the next pass.
    for action <- ["deliver", "drop"] do
      test "stops a request to #{action} all of a consumer's copies once the pass's time is out",
           c do
        account =
          stub_parking(c,
            parked: for(seq <- 1..6, do: copy(seq, c.ledger)),
            slow: {"$JS.API.STREAM.MSG.GET.", 150}
          )

        environment =
          put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
            %{"id" => "r-1", "action" => unquote(action), "consumer" => c.ledger}
          ])

        assert {:ok, %{parking: %{status: status}, refused: [late]}} =
                 Streams.ensure(@conn, environment, c.deployments, c.settings, @now, within: 600)

        assert late == "the time a pass has run out, and the rest waits for the next pass"
        assert status["handled"] == []
        # What the pass read before its time ran out, it did: the next pass goes on from there.
        assert length(FakeJetStream.messages(account, "EHOS_PARKED")) in 1..5
      end
    end

    # #2287: the parking step stops where the time of the pass ran out, and the next pass reads on
    # from the advisory it recorded.
    test "reads the advisories only while the pass has time, and records how far it read", c do
      stub_parking(c,
        parking: for(seq <- 1..6, do: advisory(seq, c.ledger, 99)),
        slow: {"$JS.API.STREAM.MSG.GET.", 100}
      )

      started = System.monotonic_time(:millisecond)

      assert {:ok, %{parking: %{status: %{"readTo" => read_to}}, refused: [late]}} =
               Streams.ensure(@conn, environment(["billing"]), c.deployments, c.settings, @now,
                 within: 500
               )

      assert System.monotonic_time(:millisecond) - started < 900
      assert read_to in 1..4
      assert late == "the time a pass has run out, and the rest waits for the next pass"
    end

    # #2307: requests that wait on a slow NATS do not keep the advisories unread until their store
    # drops them: on some passes the advisories go first.
    test "reads the advisories before the requests on some passes", c do
      read_to =
        for second <- 0..7 do
          stub_parking(c,
            parked: [copy(3, c.ledger)],
            parking: [advisory(1, c.ledger, 5)],
            unanswered: "$JS.API.STREAM.MSG.GET.EHOS_PARKED"
          )

          if second > 0, do: mock_keys_and_ca(c.keys)
          now = DateTime.add(@now, second)

          assert {:ok, %{parking: %{status: status}}} =
                   Streams.ensure(@conn, requested(c, "drop", 3), c.deployments, c.settings, now)

          status["readTo"]
        end

      assert 1 in read_to
      assert 0 in read_to
    end

    # #2307: while the store of parked messages is full, a person's drop makes room for what the
    # advisories park, so the requests go first.
    test "does the requests first while the store of parked messages is full", c do
      stub_parking(c,
        parked: [copy(3, c.ledger)],
        parking: [advisory(1, c.ledger, 5)],
        unanswered: "$JS.API.STREAM.MSG.GET.EHOS_PARKED"
      )

      environment = put_in(requested(c, "drop", 3), ["status", "eventsParked", "full"], true)

      # A pass on which the advisories would go first.
      assert {:ok, %{parking: %{status: %{"readTo" => 0}}}} =
               Streams.ensure(@conn, environment, c.deployments, c.settings, @advisories_first)
    end

    # #2307: a request for all of a consumer's copies acts on those a person could see, not on one
    # the advisories parked earlier in the same pass.
    for action <- ["drop", "deliver"] do
      test "leaves a copy parked in the same pass to a request to #{action} all of a consumer's copies",
           c do
        account =
          stub_parking(c, parked: [copy(3, c.ledger)], parking: [advisory(1, c.ledger, 5)])

        environment =
          put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
            %{"id" => "r-1", "action" => unquote(action), "consumer" => c.ledger}
          ])

        assert {:ok, %{parking: %{status: %{"readTo" => 1, "handled" => ["r-1"]}}}} =
                 Streams.ensure(@conn, environment, c.deployments, c.settings, @advisories_first)

        assert [%{seq: 4}] = FakeJetStream.messages(account, "EHOS_PARKED")
      end
    end

    # #2307: a consumer whose stream's listing the pass did not reach, or NATS refused, still has
    # its advisories copied: its stream is there, and the advisories after it go on.
    test "parks what a consumer of a stream it did not list did not take", c do
      account =
        stub_parking(c,
          parking: [advisory(1, c.ledger, 5)],
          refuse: "$JS.API.CONSUMER.LIST.billing"
        )

      assert {:ok, %{parking: %{status: %{"readTo" => 1}}}} =
               parked(c, environment(["billing"]), c.deployments)

      assert [%{seq: 1}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    test "counts the first message of the stream once its consumers took it", c do
      stub_parking(c,
        parked: [copy(3, c.ledger)],
        state: %{"billing" => at_limit()},
        consumer_info: %{{"billing", c.ledger} => %{"ack_floor" => %{"stream_seq" => 1}}}
      )

      assert {:ok, %{parking: %{status: %{"handled" => ["r-1"], "waiting" => []}}}} =
               parked(c, requested(c, "deliver", 3), c.deployments)
    end

    # The room a copy takes is gone for the next one, and a request into a stream out of room reads
    # only whether its copy is left.
    test "delivers again what the room holds, and keeps the rest of the pass's requests", c do
      account =
        stub_parking(c,
          parked: [copy(3, c.ledger), copy(4, c.ledger), copy(6, c.ledger)],
          state: %{"billing" => %{at_limit() | "bytes" => 1_073_741_824 - 1_000}},
          consumer_info: %{{"billing", c.ledger} => %{"ack_floor" => %{"stream_seq" => 0}}}
        )

      environment =
        environment(["billing"])
        |> put_in(["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "deliver", "consumer" => c.ledger, "sequence" => 3},
          %{"id" => "r-2", "action" => "deliver", "consumer" => c.ledger, "sequence" => 4},
          %{"id" => "r-3", "action" => "deliver", "consumer" => c.ledger, "sequence" => 6}
        ])
        |> put_in(["status", "eventsParked"], %{"messages" => []})

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)

      # Half the 1,000 free bytes hold one copy of about 300.
      assert status["handled"] == ["r-1"]

      assert status["waiting"] == [
               %{"id" => "r-2", "reason" => @no_room},
               %{"id" => "r-3", "reason" => @no_room}
             ]

      assert [%{seq: 4}, %{seq: 6}] = FakeJetStream.messages(account, "EHOS_PARKED")

      # r-3 was read once, to see that its copy is left: its stream had no room for it.
      assert Enum.count(FakeJetStream.reads(account), &(&1 == {"EHOS_PARKED", 6})) == 1
    end

    # A request for all of a consumer's copies into a stream out of room reads one, and waits
    # while one is left.
    test "keeps a request to deliver all again into a stream out of room, after one read", c do
      account =
        stub_parking(c,
          parked: [copy(3, c.ledger), copy(4, c.ledger)],
          state: %{"billing" => at_limit()},
          consumer_info: %{{"billing", c.ledger} => %{"ack_floor" => %{"stream_seq" => 0}}}
        )

      assert {:ok, %{parking: %{status: status}}} =
               parked(c, requested(c, "deliver", nil), c.deployments)

      assert status["handled"] == []
      assert status["waiting"] == [%{"id" => "r-1", "reason" => @no_room}]
      # Neither the copy at 3 nor what follows the one at 4 was read for the request.
      refute {"EHOS_PARKED", 3} in FakeJetStream.reads(account)
      refute {"EHOS_PARKED", 5} in FakeJetStream.reads(account)
      assert [%{seq: 3}, %{seq: 4}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    # A request to deliver all again that waits on its first copy reads no more of them, so a drop
    # after it is done in the same pass.
    test "leaves the pass's budget to a drop after a request to deliver all again that waits",
         c do
      parked = for seq <- 1..100, do: copy(seq, c.ledger)

      account =
        stub_parking(c,
          parked: parked ++ [copy(101, c.ledger)],
          state: %{"billing" => %{at_limit() | "bytes" => 1_073_741_824 - 100}},
          consumer_info: %{{"billing", c.ledger} => %{"ack_floor" => %{"stream_seq" => 0}}}
        )

      environment =
        environment(["billing"])
        |> put_in(["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "deliver", "consumer" => c.ledger},
          %{"id" => "r-2", "action" => "drop", "consumer" => c.ledger, "sequence" => 101}
        ])
        |> put_in(["status", "eventsParked"], %{"messages" => []})

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)

      # Half the 100 free bytes do not hold the first copy of about 300.
      assert status["handled"] == ["r-2"]
      assert status["waiting"] == [%{"id" => "r-1", "reason" => @no_room}]
      assert length(FakeJetStream.messages(account, "EHOS_PARKED")) == 100
    end

    # A request that waits costs the pass the one copy it read, so the requests before a drop do
    # not spend its budget twice over.
    test "spends one of the pass's budget for each request that waits on a copy", c do
      large = put_elem(copy(1, c.ledger), 2, String.duplicate("x", 2_048))
      account = stub_parking(c, parked: [large, copy(2, c.ledger)], max_payload: 1_024)

      delivers =
        for n <- 1..51, do: %{"id" => "r-#{n}", "action" => "deliver", "consumer" => c.ledger}

      environment =
        environment(["billing"])
        |> put_in(
          ["spec", "eventsParkedRequests"],
          delivers ++
            [%{"id" => "drop", "action" => "drop", "consumer" => c.ledger, "sequence" => 2}]
        )
        |> put_in(["status", "eventsParked"], %{"messages" => []})

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)

      assert status["handled"] == ["drop"]
      assert length(status["waiting"]) == 51
      assert [%{seq: 1}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    # A request to deliver all again delivers no more copies a pass than its budget, and stays.
    test "delivers again at most 100 copies a pass for a request to deliver all again", c do
      account =
        stub_parking(c,
          parked: for(seq <- 1..101, do: copy(seq, c.ledger)),
          state: %{"billing" => %{at_limit() | "bytes" => 0}},
          consumer_info: %{{"billing", c.ledger} => %{"ack_floor" => %{"stream_seq" => 0}}}
        )

      assert {:ok, %{parking: %{status: status}}} =
               parked(c, requested(c, "deliver", nil), c.deployments)

      assert status["handled"] == []
      assert status["waiting"] == []
      assert [%{seq: 101}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    # A request into a stream out of room whose copy a person dropped is done, not left waiting.
    test "does a request to deliver again whose copy is gone, though its stream has no room", c do
      stub_parking(c,
        parked: [copy(3, c.ledger)],
        state: %{"billing" => at_limit()},
        consumer_info: %{{"billing", c.ledger} => %{"ack_floor" => %{"stream_seq" => 0}}}
      )

      environment =
        environment(["billing"])
        |> put_in(["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "deliver", "consumer" => c.ledger, "sequence" => 3},
          %{"id" => "r-2", "action" => "deliver", "consumer" => c.ledger, "sequence" => 9}
        ])
        |> put_in(["status", "eventsParked"], %{"messages" => []})

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)

      assert status["handled"] == ["r-2"]
      assert status["waiting"] == [%{"id" => "r-1", "reason" => @no_room}]
    end

    # #2124, D-218: a copy parked before NATS's largest message was lowered waits to be dropped.
    test "keeps a request to deliver again a copy NATS takes no more, and says to drop it", c do
      large = put_elem(copy(3, c.ledger), 2, String.duplicate("x", 2_048))
      account = stub_parking(c, parked: [large], max_payload: 1_024)

      assert {:ok, %{parking: %{status: status}, refused: []}} =
               parked(c, requested(c, "deliver", 3), c.deployments)

      assert status["handled"] == []

      assert status["waiting"] == [
               %{
                 "id" => "r-1",
                 "reason" =>
                   "The message is larger than NATS takes now, so the operator cannot deliver " <>
                     "it again. Drop the message.",
                 "sequence" => 3
               }
             ]

      assert [%{seq: 3}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    test "delivers a copy once when a pass that published it did not delete it", c do
      again = "#{@invoices}.again.#{c.ledger}"

      published =
        {6, again, ~s({"invoice_id":"inv-5"}),
         [{"Nats-Msg-Id", "EHOS_PARKED.3.#{c.ledger}.2026-11-28T11:00:00.123456789Z"}]}

      account = stub_parking(c, parked: [copy(3, c.ledger)], billing: [published])

      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "deliver", "consumer" => c.ledger, "sequence" => 3}
        ])

      assert {:ok, %{parking: %{status: %{"handled" => ["r-1"]}}}} =
               parked(c, environment, c.deployments)

      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
      assert [%{seq: 5}, %{seq: 6}] = FakeJetStream.messages(account, "billing")
    end

    # A stream made again counts from 1: a copy of it, or delivered from it, is not one before it.
    # Parked in the same second as the older copy: JetStream stored them nanoseconds apart.
    test "delivers again a copy at a sequence an older copy had, stored at another time", c do
      again = "#{@invoices}.again.#{c.ledger}"

      published =
        {6, again, "{}",
         [{"Nats-Msg-Id", "EHOS_PARKED.3.#{c.ledger}.2026-11-28T11:00:00.000000001Z"}]}

      account = stub_parking(c, parked: [copy(3, c.ledger)], billing: [published])

      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "deliver", "consumer" => c.ledger, "sequence" => 3}
        ])

      assert {:ok, %{parking: %{status: %{"handled" => ["r-1"]}}}} =
               parked(c, environment, c.deployments)

      assert [%{seq: 5}, %{seq: 6}, %{seq: 7, subject: ^again}] =
               FakeJetStream.messages(account, "billing")
    end

    test "parks a message at a sequence an older copy had, published at another time", c do
      older =
        {1, "$EHOS.PARKED.billing.#{c.ledger}", "{}",
         [{"Nats-Msg-Id", "billing.5.#{c.ledger}.2026-11-01T00:00:00Z"}]}

      account = stub_parking(c, parked: [older], parking: [advisory(1, c.ledger, 5)])

      assert {:ok, %{parking: %{parked: [_copy]}}} =
               parked(c, environment(["billing"]), c.deployments)

      assert [%{seq: 1}, %{seq: 2}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    test "records as lost an advisory whose sequence holds a later message or another event", c do
      later = advisory(1, c.ledger, 5, "2026-11-28T10:00:00Z")
      other = advisory(2, c.ledger, 7)

      account =
        stub_parking(c,
          billing: [{7, "billing.other.v1", "{}", [{"Nats-Msg-Id", "event-7"}]}],
          parking: [later, other]
        )

      assert {:ok, %{parking: %{status: status}}} =
               parked(c, environment(["billing"]), c.deployments)

      assert %{
               "readTo" => 2,
               "count" => 0,
               "lost" => [%{"streamSequence" => 5}, %{"streamSequence" => 7}]
             } =
               status

      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
    end

    test "keeps a request to deliver again to a consumer NATS refused to change to take it", c do
      [parking, parked] = Parking.configs(1_073_741_824)
      old = Map.put(consumer("office", @ledger, :recent), "filter_subjects", [@invoices])

      account =
        FakeJetStream.stub(
          %{
            "billing" => {stream("billing"), [{c.ledger, old}]},
            "EHOS_PARKING" => {parking, []},
            "EHOS_PARKED" => {parked, []}
          },
          messages: %{
            "billing" => [{5, @invoices, "{}", [{"Nats-Msg-Id", "event-5"}]}],
            "EHOS_PARKED" => [copy(3, c.ledger)]
          },
          refuse: "$JS.API.CONSUMER.CREATE"
        )

      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "deliver", "consumer" => c.ledger, "sequence" => 3}
        ])

      assert {:ok, %{parking: %{status: %{"handled" => []}}, refused: [_ | _]}} =
               parked(c, environment, c.deployments)

      assert [%{seq: 3}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    test "keeps a request to deliver again to a consumer whose configuration NATS did not give",
         c do
      account = stub_parking(c, parked: [copy(3, c.ledger)], refuse: "$JS.API.CONSUMER.INFO")

      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "deliver", "consumer" => c.ledger, "sequence" => 3}
        ])

      assert {:ok, %{parking: %{status: %{"handled" => []}}}} =
               parked(c, environment, c.deployments)

      assert [%{seq: 3}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    test "copies the advisory of a consumer a grant names that NATS refused to make again", c do
      [parking, parked] = Parking.configs(1_073_741_824)

      account =
        FakeJetStream.stub(
          %{
            "billing" => {stream("billing"), []},
            "EHOS_PARKING" => {parking, []},
            "EHOS_PARKED" => {parked, []}
          },
          messages: %{
            "billing" => [{5, @invoices, "{}", [{"Nats-Msg-Id", "event-5"}]}],
            "EHOS_PARKING" => [advisory(1, c.ledger, 5)]
          },
          refuse: "$JS.API.CONSUMER.CREATE"
        )

      assert {:ok, %{parking: %{status: %{"readTo" => 1, "count" => 1}}}} =
               parked(c, environment(["billing"]), c.deployments)

      assert [%{subject: subject}] = FakeJetStream.messages(account, "EHOS_PARKED")
      assert subject == "$EHOS.PARKED.billing.#{c.ledger}"
    end

    test "keeps the parking streams with the last publisher while an advisory is unread", c do
      [parking, parked] = Parking.configs(1_073_741_824)

      account =
        FakeJetStream.stub(
          %{"EHOS_PARKING" => {parking, []}, "EHOS_PARKED" => {parked, []}},
          messages: %{"EHOS_PARKING" => [advisory(1, c.ledger, 5)]}
        )

      environment =
        put_in(environment(["billing"]), ["status", "eventsParked"], %{"readTo" => 0})

      assert {:ok, %{parking: %{status: %{"readTo" => 1}}}} = parked(c, environment, [])
      refute Enum.any?(FakeJetStream.writes(account), &match?({:delete_stream, _}, &1))
    end

    test "lists nothing of the last pass when it makes the stream of parked messages again", c do
      [parking, _parked] = Parking.configs(1_073_741_824)

      account =
        FakeJetStream.stub(
          %{
            "billing" => {stream("billing"), [{c.ledger, consumer("office", @ledger, :recent)}]},
            "EHOS_PARKING" => {parking, []}
          },
          messages: %{
            "billing" => [
              {5, @invoices, "{}", [{"Nats-Msg-Id", "event-5"}, {"Ehos-Key", "key-5"}]}
            ],
            "EHOS_PARKING" => [advisory(1, c.ledger, 5)]
          }
        )

      environment =
        put_in(environment(["billing"]), ["status", "eventsParked"], %{
          "count" => 1,
          "messages" => [%{"sequence" => 1, "id" => "event-old"}]
        })

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)
      assert %{"count" => 1, "messages" => [%{"sequence" => 1, "id" => "event-5"}]} = status
      assert [%{seq: 1}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    test "keeps no reason of the last pass when it makes the stream of parked messages again",
         c do
      [parking, _parked] = Parking.configs(1_073_741_824)

      FakeJetStream.stub(
        %{
          "billing" => {stream("billing"), [{c.ledger, consumer("office", @ledger, :recent)}]},
          "EHOS_PARKING" => {parking, []}
        },
        unanswered: "$JS.API.STREAM.MSG.GET.EHOS_PARKED"
      )

      environment =
        environment(["billing"])
        |> put_in(["spec", "eventsParkedRequests"], [
          %{"id" => "r-0", "action" => "drop", "consumer" => c.ledger, "sequence" => 4},
          %{"id" => "r-1", "action" => "drop", "consumer" => c.ledger, "sequence" => 7}
        ])
        |> put_in(["status", "eventsParked"], %{
          "waiting" => [%{"id" => "r-1", "reason" => "too large", "sequence" => 7}]
        })

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)
      assert status["waiting"] == []
    end

    test "records as lost a message its stream no longer holds", c do
      stub_parking(c, parking: [advisory(1, c.ledger, 9)])

      assert {:ok, %{parking: %{status: status}}} =
               parked(c, environment(["billing"]), c.deployments)

      assert %{"readTo" => 1, "count" => 0, "lost" => [lost]} = status
      assert %{"consumer" => _, "streamSequence" => 9, "application" => "office"} = lost
    end

    test "leaves a parked message of another consumer than the request names", c do
      account = stub_parking(c, parked: [copy(3, "other")])

      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
          %{"id" => "r-3", "action" => "drop", "consumer" => c.ledger, "sequence" => 3}
        ])

      assert {:ok, %{parking: %{status: %{"handled" => ["r-3"], "count" => 1}}}} =
               parked(c, environment, c.deployments)

      assert [%{seq: 3}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    @tag evidence: "#2130"
    test "acts only on the copy a request names, and on the copy at its sequence otherwise", c do
      account = stub_parking(c, parked: [copy(3, c.ledger), copy(4, c.ledger)])

      request = fn id, sequence, named ->
        Map.merge(
          %{"id" => id, "action" => "drop", "consumer" => c.ledger, "sequence" => sequence},
          named
        )
      end

      # The copy listed when the person asked; another one, as after EHOS_PARKED was made
      # again; and a request written before requests named their copy.
      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
          request.("r-1", 3, %{"parkedId" => "event-5", "parkedAt" => "2026-11-28T12:00:00Z"}),
          request.("r-2", 4, %{"parkedId" => "event-5", "parkedAt" => "2026-12-01T08:00:00Z"}),
          request.("r-3", 4, %{"parkedId" => "event-9"})
        ])

      assert {:ok, %{parking: %{status: %{"handled" => ["r-1", "r-2", "r-3"]}}}} =
               parked(c, environment, c.deployments)

      assert [%{seq: 4}] = FakeJetStream.messages(account, "EHOS_PARKED")

      mock_keys_and_ca(c.keys)

      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
          request.("r-4", 4, %{})
        ])

      assert {:ok, %{parking: %{status: %{"handled" => ["r-4"]}}}} =
               parked(c, environment, c.deployments)

      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
    end

    test "drops every parked message of a consumer, and does a request once", c do
      account = stub_parking(c, parked: [copy(3, c.ledger), copy(4, c.ledger), copy(5, "other")])
      request = %{"id" => "r-2", "action" => "drop", "consumer" => c.ledger}

      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [request])

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)
      assert %{"handled" => ["r-2"], "count" => 1} = status
      assert [%{seq: 5}] = FakeJetStream.messages(account, "EHOS_PARKED")

      done = put_in(environment, ["status", "eventsParked"], status)
      writes = length(FakeJetStream.writes(account))
      mock_keys_and_ca(c.keys)
      assert {:ok, _result} = parked(c, done, c.deployments)
      assert Enum.drop(FakeJetStream.writes(account), writes) == []
    end

    test "does at most 100 messages of all requests in a pass; the rest wait", c do
      account = stub_parking(c, parked: Enum.map(1..101, &copy(&1, c.ledger)))

      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "drop", "consumer" => c.ledger},
          %{"id" => "r-2", "action" => "drop", "consumer" => c.ledger, "sequence" => 101}
        ])

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)
      assert %{"handled" => [], "count" => 1} = status
      assert [%{seq: 101}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    # #2307: the request waits for the consumer to be in place; what it did not take is parked.
    test "keeps a request of a consumer whose stream NATS did not list, and parks what it did not take",
         c do
      account =
        stub_parking(c,
          parked: [copy(3, c.ledger)],
          parking: [advisory(1, c.ledger, 5)],
          refuse: "$JS.API.CONSUMER.LIST.billing"
        )

      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "deliver", "consumer" => c.ledger}
        ])

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)
      assert %{"handled" => [], "readTo" => 1} = status
      assert [%{seq: 3}, %{seq: 4}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    test "reads past an advisory of a consumer whose publisher is not in the environment", c do
      waiting = Streams.consumer_name("office", "shop.order_placed.v2", @ledger)

      deployments = [
        deployment("billing", publishes: [@invoices]),
        deployment("office",
          subscribes: %{@invoices => [@ledger], "shop.order_placed.v2" => [@ledger]}
        )
      ]

      stub_parking(c, parking: [advisory(1, waiting, 5)])

      assert {:ok, %{parking: %{status: %{"readTo" => 1, "count" => 0}}}} =
               parked(c, environment(["billing"]), deployments)
    end

    test "keeps a request whose message NATS refused to deliver again, for the next pass", c do
      account = stub_parking(c, parked: [copy(3, c.ledger)], full: "billing")

      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "deliver", "consumer" => c.ledger}
        ])

      assert {:ok, %{parking: %{status: status}, refused: [refusal]}} =
               parked(c, environment, c.deployments)

      assert refusal =~ "maximum bytes exceeded"
      assert %{"handled" => [], "count" => 1, "messages" => [%{"sequence" => 3}]} = status
      assert [%{seq: 3}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    test "keeps each request, and stops at the advisories, when NATS does not read parked messages",
         c do
      account =
        stub_parking(c,
          parked: [copy(3, c.ledger)],
          parking: [advisory(1, c.ledger, 5)],
          refuse: "$JS.API.STREAM.MSG.GET.EHOS_PARK"
        )

      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "drop", "consumer" => c.ledger, "sequence" => 3},
          %{"id" => "r-2", "action" => "deliver", "consumer" => c.ledger}
        ])

      assert {:ok, %{parking: %{status: status}, refused: [refusal | _]}} =
               parked(c, environment, c.deployments)

      assert refusal =~ "insufficient resources"
      assert %{"handled" => [], "readTo" => 0} = status
      assert [%{seq: 3}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    test "stops at an advisory whose message NATS does not read, and reads past one unreadable",
         c do
      unreadable = {1, "$JS.EVENT.ADVISORY.CONSUMER.MAX_DELIVERIES.billing.x", "not json", []}

      account =
        stub_parking(c,
          parking: [unreadable, advisory(2, c.ledger, 5)],
          refuse: "$JS.API.STREAM.MSG.GET.billing"
        )

      assert {:ok, %{parking: %{status: status}, refused: [refusal]}} =
               parked(c, environment(["billing"]), c.deployments)

      assert refusal =~ "insufficient resources"
      assert %{"readTo" => 1, "count" => 0} = status
      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
    end

    test "does a request for a message no longer parked, or with no consumer named", c do
      account = stub_parking(c, parked: [copy(3, c.ledger)])

      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "deliver", "consumer" => c.ledger, "sequence" => 9},
          %{"id" => "r-2", "action" => "drop"}
        ])

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)
      assert %{"handled" => ["r-1", "r-2"], "count" => 1} = status
      assert [%{seq: 3}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    test "does a request to deliver again to a consumer no grant names, and keeps its copy", c do
      account = stub_parking(c, parked: [copy(3, "office_sgone")])

      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "deliver", "consumer" => "office_sgone"}
        ])

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)
      assert %{"handled" => ["r-1"], "count" => 1, "messages" => [%{"sequence" => 3}]} = status
      assert [%{seq: 3}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    test "keeps one copy of a message whose pass did not record it", c do
      account = stub_parking(c, parking: [advisory(1, c.ledger, 5)])
      assert {:ok, _result} = parked(c, environment(["billing"]), c.deployments)

      # The status was not written: the next pass reads the same advisory.
      mock_keys_and_ca(c.keys)

      assert {:ok, %{parking: %{status: status}, refused: []}} =
               parked(c, environment(["billing"]), c.deployments)

      assert %{"readTo" => 1, "count" => 1, "messages" => [%{"sequence" => 1}]} = status
      assert [%{seq: 1}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    test "lists only what the stream of parked messages holds, as after a lost volume", c do
      stub_parking(c, parked: [copy(1, c.ledger)])

      environment =
        put_in(environment(["billing"]), ["status", "eventsParked"], %{
          "count" => 2,
          "messages" => [%{"sequence" => 7}, %{"sequence" => 8}]
        })

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)
      assert %{"count" => 1, "messages" => [%{"sequence" => 1}]} = status
    end

    test "parks a message delivered again under the id it was published with", c do
      again = [{"Nats-Msg-Id", "EHOS_PARKED.3.#{c.ledger}"}, {"Ehos-Parked-Id", "event-5"}]

      account =
        stub_parking(c,
          billing: [{6, "#{@invoices}.again.#{c.ledger}", "{}", again}],
          parking: [advisory(1, c.ledger, 6)]
        )

      assert {:ok, %{parking: %{status: %{"messages" => [%{"id" => "event-5"}]}}}} =
               parked(c, environment(["billing"]), c.deployments)

      [copy] = FakeJetStream.messages(account, "EHOS_PARKED")
      assert {"Ehos-Parked-Id", "event-5"} in copy.headers

      assert {"Nats-Msg-Id", "billing.6.#{c.ledger}.2026-11-28T11:00:00.123456789Z"} in copy.headers
    end

    test "lists the oldest copies first when one is dropped and another parked in a pass", c do
      account =
        stub_parking(c,
          parked: Enum.map(1..101, &copy(&1, c.ledger)),
          parking: [advisory(1, c.ledger, 5)]
        )

      environment =
        environment(["billing"])
        |> put_in(["status", "eventsParked"], %{
          "count" => 101,
          "messages" => Enum.map(1..100, &%{"sequence" => &1, "consumer" => c.ledger})
        })
        |> put_in(["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "drop", "consumer" => c.ledger, "sequence" => 1}
        ])

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)
      assert %{"handled" => ["r-1"], "count" => 101} = status
      assert Enum.map(status["messages"], & &1["sequence"]) == Enum.to_list(2..101)
      assert length(FakeJetStream.messages(account, "EHOS_PARKED")) == 101
    end

    # Whether the pass that made it parked or stopped first: the stream says when it was made.
    test "reads from its first advisory a stream of advisories made after the one recorded", c do
      [_parking, parked] = Parking.configs(1_073_741_824)

      FakeJetStream.stub(
        %{
          "billing" => {stream("billing"), [{c.ledger, consumer("office", @ledger, :recent)}]},
          "EHOS_PARKED" => {parked, []}
        },
        messages: %{
          "billing" => [
            {5, @invoices, "{}", [{"Nats-Msg-Id", "event-5"}]},
            {6, @invoices, "{}", [{"Nats-Msg-Id", "event-6"}]}
          ],
          "EHOS_PARKING" => [advisory(1, c.ledger, 5), advisory(2, c.ledger, 6)]
        }
      )

      environment =
        put_in(environment(["billing"]), ["status", "eventsParked"], %{
          "readTo" => 1,
          "advisoriesSince" => "2026-11-01T00:00:00Z"
        })

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)
      assert %{"readTo" => 2, "count" => 2, "unseen" => 0} = status
    end

    test "reads from its first advisory a stream of advisories a stopped pass made", c do
      [_parking, parked] = Parking.configs(1_073_741_824)

      account =
        FakeJetStream.stub(
          %{
            "billing" => {stream("billing"), [{c.ledger, consumer("office", @ledger, :recent)}]},
            "EHOS_PARKED" => {parked, []}
          },
          messages: %{
            "billing" => [
              {5, @invoices, "{}", [{"Nats-Msg-Id", "event-5"}]},
              {6, @invoices, "{}", [{"Nats-Msg-Id", "event-6"}]}
            ],
            "EHOS_PARKING" => [advisory(1, c.ledger, 5), advisory(2, c.ledger, 6)]
          },
          unanswered: "$JS.API.CONSUMER.INFO"
        )

      # The status a pass before the volume was lost wrote.
      environment =
        put_in(environment(["billing"]), ["status", "eventsParked"], %{
          "readTo" => 1,
          "advisoriesSince" => "2026-11-01T00:00:00Z"
        })

      # The first pass makes EHOS_PARKING, and NATS stops answering before it parks.
      assert {:ok, %{parking: nil}} = parked(c, environment, c.deployments)
      assert "EHOS_PARKING" in Map.keys(FakeJetStream.streams(account))

      FakeJetStream.answer(account)
      mock_keys_and_ca(c.keys)

      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, c.deployments)
      assert %{"readTo" => 2, "count" => 2, "unseen" => 0} = status
    end

    test "tries no stream of parked messages after NATS does not answer for the advisories'", c do
      [parking, _parked] = Parking.configs(1_073_741_824)

      account =
        FakeJetStream.stub(
          %{
            "billing" => {stream("billing"), [{c.ledger, consumer("office", @ledger, :recent)}]},
            "EHOS_PARKING" => {parking, []}
          },
          unanswered: "$JS.API.STREAM.INFO.EHOS_PARKING"
        )

      parked(c, environment(["billing"]), c.deployments)

      refute Enum.any?(
               FakeJetStream.writes(account),
               &match?({:create_stream, %{"name" => "EHOS_PARKED"}}, &1)
             )
    end

    test "parks and does requests in a pass NATS stopped at a refusal", c do
      account =
        stub_parking(c, parked: [copy(3, c.ledger)], refuse: "$JS.API.CONSUMER.CREATE")

      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "drop", "consumer" => c.ledger, "sequence" => 3}
        ])

      # A second engine consumer's durable consumer is refused, as at the account's limit.
      deployments = [
        deployment("billing", publishes: [@invoices]),
        deployment("office", subscribes: %{@invoices => [@ledger, "office.books:inbox:others"]})
      ]

      assert {:ok, %{parking: %{status: %{"handled" => ["r-1"]}}, refused: [_ | _]}} =
               parked(c, environment, deployments)

      assert FakeJetStream.messages(account, "EHOS_PARKED") == []
    end

    test "parks nothing in a pass NATS stopped answering while it read the consumers", c do
      account =
        stub_parking(c,
          parked: [copy(3, c.ledger)],
          refuse: "$JS.API.CONSUMER.CREATE",
          unanswered: "$JS.API.CONSUMER.INFO"
        )

      deployments = [
        deployment("billing", publishes: [@invoices]),
        deployment("office", subscribes: %{@invoices => [@ledger, "office.books:inbox:others"]})
      ]

      environment =
        put_in(environment(["billing"]), ["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "drop", "consumer" => c.ledger, "sequence" => 3}
        ])

      assert {:ok, %{parking: nil, unread: [_ | _]}} = parked(c, environment, deployments)
      assert [%{seq: 3}] = FakeJetStream.messages(account, "EHOS_PARKED")
    end

    test "keeps the parking streams with the last publisher while a copy is parked, and then not",
         c do
      [parking, parked] = Parking.configs(1_073_741_824)

      account =
        FakeJetStream.stub(
          %{"EHOS_PARKING" => {parking, []}, "EHOS_PARKED" => {parked, []}},
          messages: %{"EHOS_PARKED" => [copy(3, c.ledger)]}
        )

      # The pass after the last publisher left keeps the copy.
      assert {:ok, %{streams: [], parking: %{status: status}}} =
               parked(c, environment(["billing"]), [])

      assert %{"count" => 1} = status
      refute Enum.any?(FakeJetStream.writes(account), &match?({:delete_stream, _}, &1))

      # With no stream recorded, a person may still drop it.
      environment =
        environment([])
        |> put_in(["status", "eventsParked"], status)
        |> put_in(["spec", "eventsParkedRequests"], [
          %{"id" => "r-1", "action" => "drop", "consumer" => c.ledger}
        ])

      mock_keys_and_ca(c.keys)
      assert {:ok, %{parking: %{status: status}}} = parked(c, environment, [])
      assert %{"count" => 0, "handled" => ["r-1"]} = status

      # Once nothing is parked, the streams go, and the status says none.
      mock_keys_and_ca(c.keys)
      done = put_in(environment, ["status", "eventsParked"], status)
      assert {:ok, %{parking: :none}} = parked(c, done, [])

      assert Enum.sort(for {:delete_stream, name} <- FakeJetStream.writes(account), do: name) ==
               ["EHOS_PARKED", "EHOS_PARKING"]
    end

    test "keeps the reason of a terminated message printable and within the status's limit", c do
      data = %{
        "type" => "io.nats.jetstream.advisory.v1.terminated",
        "stream" => "billing",
        "consumer" => c.ledger,
        "stream_seq" => 5,
        "deliveries" => 1,
        "reason" => "unreadable\r\nEhos-Key: forged " <> String.duplicate("x", 2000)
      }

      advisory =
        {1, "$JS.EVENT.ADVISORY.CONSUMER.MSG_TERMINATED.billing.#{c.ledger}", Jason.encode!(data),
         []}

      stub_parking(c, parking: [advisory])

      assert {:ok, %{parking: %{parked: [%{"reason" => reason}]}}} =
               parked(c, environment(["billing"]), c.deployments)

      assert byte_size(reason) == 1024
      assert String.starts_with?(reason, "unreadable??Ehos-Key: forged x")
    end
  end

  # The account of the setup's grant with its streams and consumer as the pass makes them, the
  # advisories `opts[:parking]` and the copies `opts[:parked]` holds, and billing's message 5.
  defp stub_parking(c, opts) do
    [parking, parked] = Parking.configs(1_073_741_824)

    FakeJetStream.stub(
      %{
        "billing" =>
          {stream("billing"),
           [{c.ledger, consumer("office", @ledger, :recent)} | opts[:consumers] || []]},
        "EHOS_PARKING" => {parking, []},
        "EHOS_PARKED" => {parked, []}
      },
      messages: %{
        "billing" =>
          [
            {5, @invoices, ~s({"invoice_id":"inv-5"}),
             [{"Nats-Msg-Id", "event-5"}, {"Ehos-Key", "key-5"}, {"Ehos-Correlation-Id", "run-5"}]}
          ] ++ (opts[:billing] || []),
        "EHOS_PARKING" => opts[:parking] || [],
        "EHOS_PARKED" => opts[:parked] || []
      },
      full: opts[:full],
      state: opts[:state],
      consumer_info: opts[:consumer_info],
      max_payload: opts[:max_payload] || 1_048_576,
      refuse: opts[:refuse],
      unanswered: opts[:unanswered],
      slow: opts[:slow]
    )
  end

  defp advisory(seq, consumer, stream_seq, timestamp \\ nil) do
    data = %{
      "type" => "io.nats.jetstream.advisory.v1.max_deliver",
      "stream" => "billing",
      "consumer" => consumer,
      "stream_seq" => stream_seq,
      "deliveries" => 10
    }

    data = if timestamp, do: Map.put(data, "timestamp", timestamp), else: data

    {seq, "$JS.EVENT.ADVISORY.CONSUMER.MAX_DELIVERIES.billing.#{consumer}", Jason.encode!(data),
     []}
  end

  # A stream at its size limit, its 1,000 messages of about 1 MiB each.
  defp at_limit,
    do: %{
      "messages" => 1_000,
      "bytes" => 1_073_741_824,
      "first_seq" => 1,
      "last_seq" => 1_000,
      "subjects" => %{}
    }

  defp with_payroll(c),
    do: c.deployments ++ [deployment("payroll", subscribes: %{@invoices => [@books]})]

  defp requested(c, action, sequence) do
    environment(["billing"])
    |> put_in(["spec", "eventsParkedRequests"], [
      %{"id" => "r-1", "action" => action, "consumer" => c.ledger, "sequence" => sequence}
    ])
    |> put_in(["status", "eventsParked"], %{"messages" => [%{"sequence" => sequence}]})
  end

  defp copy(seq, consumer) do
    {seq, "$EHOS.PARKED.billing.#{consumer}", ~s({"invoice_id":"inv-5"}),
     [
       {"Ehos-Key", "key-5"},
       {"Ehos-Correlation-Id", "run-5"},
       {"Ehos-Parked-Id", "event-5"},
       {"Ehos-Parked-At", "2026-11-28T12:00:00Z"},
       {"Ehos-Parked-Deliveries", "10"},
       {"Ehos-Parked-Event", @invoices}
     ]}
  end

  defp published_copy(seq, consumer, at) do
    {seq, subject, data, headers} = copy(seq, consumer)
    {seq, subject, data, headers ++ [{"Ehos-Parked-Published-At", at}]}
  end

  # What a pass made; what it read of the consumers is the tests' below that name it.
  defp ensure(c, environment, deployments) do
    with {:ok, result} <- read(c, environment, deployments),
         do: {:ok, Map.drop(result, [:delivery, :unread, :in_place, :awaited])}
  end

  # What a pass wrote of the publishers' streams and the grants' consumers; the parking streams,
  # what is parked and the consumers changed to its limits are the tests' below that name them
  # (D-216).
  defp writes(account) do
    Enum.reject(FakeJetStream.writes(account), fn
      {:create_stream, %{"name" => "EHOS_" <> _}} -> true
      {:update_consumer, _stream, _config} -> true
      _write -> false
    end)
  end

  # What a pass made and read of the consumers; what it parked is the tests' below that name it.
  defp read(c, environment, deployments) do
    with {:ok, result} <- parked(c, environment, deployments),
         do: {:ok, Map.drop(result, [:parking, :wanted])}
  end

  defp parked(c, environment, deployments, floors \\ nil),
    do: Streams.ensure(@conn, environment, deployments, c.settings, @now, floors: floors)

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
            maybe_put(
              %{"name" => name, "consumers" => consumers},
              "granted",
              granted(opts, consumers)
            )
          end)
      )

    metadata = %{
      "name" => "#{application}-staging",
      "uid" => opts[:uid] || "#{application}-uid",
      "generation" => opts[:generation] || 1
    }

    %{"metadata" => metadata, "spec" => spec}
  end

  # D-226: since when each engine consumer's grant is in force, as the governance plane writes it.
  defp granted(opts, consumers) do
    case opts[:granted] do
      nil ->
        nil

      times ->
        for consumer <- consumers, do: %{"consumer" => consumer, "since" => times[consumer]}
    end
  end

  # D-226: the publisher, and office subscribing with each engine consumer of `granted`, whose
  # grant is in force since its time.
  defp granted_deployments(granted) do
    [
      deployment("billing", publishes: [@invoices]),
      deployment("office",
        subscribes: %{@invoices => granted |> Map.keys() |> Enum.sort()},
        granted: granted
      )
    ]
  end

  # #2531: the consumer an earlier pass made again at 10:59 for its grant of 12:05, ahead of the
  # clock, which did not take message 5, of 11:00, by 11:40, as the advisory at sequence
  # `opts[:advisory]` of EHOS_PARKING, 1 unless given, says.
  defp stub_ahead(c, opts) do
    [parking, parked] = Parking.configs(1_073_741_824)

    stub =
      FakeJetStream.stub(
        %{
          "billing" =>
            {stream("billing"), [{c.ledger, granted_consumer(@ledger, "2026-11-28T12:05:00Z")}]},
          "EHOS_PARKING" => {parking, []},
          "EHOS_PARKED" => {parked, []}
        },
        messages: %{
          "billing" =>
            [{5, @invoices, "{}", [{"Nats-Msg-Id", "event-5"}]}] ++ (opts[:billing] || []),
          "EHOS_PARKING" =>
            [advisory(opts[:advisory] || 1, c.ledger, 5, "2026-11-28T11:40:00Z")] ++
              (opts[:parking] || [])
        },
        consumer_info: %{{"billing", c.ledger} => %{"created" => "2026-11-28T10:59:00Z"}},
        refuse: opts[:refuse]
      )

    mock_keys_and_ca(c.keys)
    stub
  end

  defp unknown_since(environment, at),
    do: put_in(environment, ["status", "eventsParked"], %{"readTo" => 0, "unknownSince" => at})

  # A consumer started at `since`, whose metadata names `since` as its grant's time.
  defp granted_consumer(engine_consumer, since) do
    "office"
    |> consumer(engine_consumer, :recent)
    |> Map.put("opt_start_time", since)
    |> Map.put("metadata", %{"ehos_granted" => since})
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
    name = Streams.consumer_name(application, event, engine_consumer)

    %{
      "durable_name" => name,
      "filter_subjects" => [event, "#{event}.again.#{name}"],
      "ack_policy" => "explicit",
      "ack_wait" => 30_000_000_000,
      "backoff" => Enum.map(@backoff, &(&1 * 1_000_000_000)),
      "max_ack_pending" => 1_000,
      "max_deliver" => 10,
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
