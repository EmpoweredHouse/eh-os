defmodule Ehos.Operator.Nats.JetStreamTest do
  # D-206 (#1954): the operator's user of an environment's account, issued for one pass, may only
  # call the JetStream API, and its connection is closed whatever the pass does.
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.NatsJwt
  alias Ehos.Operator.Nats.{ConnectorMock, JetStream, Keys}

  @moduletag evidence: "D-206"

  @now ~U[2026-11-28 12:00:00Z]

  setup :verify_on_exit!

  setup do
    %{cert: ca} = :public_key.pkix_test_root_cert(~c"EHOS test CA", [])
    %{account: Keys.account(Keys.new(), "uid-1"), ca: ca, settings: Ehos.NatsSettings.settings()}
  end

  test "connects as a user that may only call the JetStream API and take its own replies, for 5 minutes",
       c do
    connection = expect_connect()
    expect(ConnectorMock, :close, fn ^connection -> :ok end)

    assert JetStream.as_account(
             c.settings,
             c.ca,
             c.account,
             @now,
             "ehos-streams",
             fn ^connection ->
               :done
             end
           ) == :done

    assert_received {:connected_as, jwt}
    assert {:ok, claims} = NatsJwt.verify(jwt)
    assert claims["nats"]["pub"] == %{"allow" => ["$JS.API.>"]}
    assert claims["nats"]["sub"] == %{"allow" => ["_INBOX.#{claims["sub"]}.>"]}
    assert_received {:inbox, inbox}
    assert inbox == "_INBOX.#{claims["sub"]}."
    assert claims["exp"] == DateTime.to_unix(DateTime.add(@now, 5, :minute))
  end

  # #1954's review: a pass that raises leaves no connection open until its user expires.
  test "closes the connection when the pass raises", c do
    connection = expect_connect()
    expect(ConnectorMock, :close, fn ^connection -> :ok end)

    assert_raise RuntimeError, fn ->
      JetStream.as_account(c.settings, c.ca, c.account, @now, "ehos-streams", fn _connection ->
        raise "a reply of another shape"
      end)
    end
  end

  # #2107: what a stream holds of the events its consumers take, and what each consumer holds, read
  # without a message's payload.
  test "reads what a stream and a consumer hold, and says why when NATS does not say it" do
    connection = self()
    info = %{"config" => %{"max_age" => 1}, "state" => %{"first_seq" => 1}, "cluster" => %{}}
    consumer = %{"num_pending" => 2, "ack_floor" => %{"consumer_seq" => 1}}

    mock_requests([
      {"$JS.API.STREAM.INFO.billing", ~s({"subjects_filter":"billing.>"}), info},
      {"$JS.API.STREAM.INFO.billing", nil, %{"error" => %{"code" => 404}}},
      {"$JS.API.STREAM.INFO.billing", nil,
       %{"error" => %{"code" => 503, "description" => "busy"}}},
      {"$JS.API.STREAM.INFO.billing", nil, %{"config" => %{}}},
      {"$JS.API.STREAM.INFO.billing", nil, :timeout},
      {"$JS.API.CONSUMER.INFO.billing.ledger", "", consumer},
      {"$JS.API.CONSUMER.INFO.billing.ledger", "", %{"error" => %{"code" => 404}}},
      {"$JS.API.CONSUMER.INFO.billing.ledger", "", %{"error" => %{"code" => 503}}},
      {"$JS.API.CONSUMER.INFO.billing.ledger", "", %{"num_pending" => 2}},
      {"$JS.API.CONSUMER.INFO.billing.ledger", "", :timeout}
    ])

    streams = for _ <- 1..5, do: JetStream.stream_info(connection, "billing", "billing.>")
    consumers = for _ <- 1..5, do: JetStream.consumer_info(connection, "billing", "ledger")

    assert streams == [
             {:ok, Map.take(info, ["config", "state"])},
             {:ok, nil},
             {:error, "NATS did not say what billing holds: busy"},
             {:error, "NATS did not say what billing holds: no state given"},
             {:error, "NATS did not answer within 5 seconds"}
           ]

    assert consumers == [
             {:ok, consumer},
             {:ok, nil},
             {:error,
              "NATS did not say what the consumer ledger of billing holds: no reason given"},
             {:error,
              "NATS did not say what the consumer ledger of billing holds: no state given"},
             {:error, "NATS did not answer within 5 seconds"}
           ]
  end

  # #2124: a message too large for the client or for the stream, never one refused for room.
  test "tells a message too large to keep from a refusal that may pass" do
    assert JetStream.too_large?(JetStream.unanswered(:too_large))

    assert JetStream.too_large?(
             "NATS did not keep a message on $EHOS.PARKED.billing.x: message size exceeds maximum allowed"
           )

    refute JetStream.too_large?(
             "NATS did not keep a message on $EHOS.PARKED.billing.x: maximum bytes exceeded"
           )

    refute JetStream.too_large?(JetStream.unanswered(:refused))
  end

  # D-226: NATS writes its own keys, `_nats.*`, into a consumer's metadata again at each change;
  # only the operator's keys must be kept as given.
  test "refuses a consumer NATS changed without the operator's metadata, whatever it writes of its own" do
    given = %{"_nats.ver" => "2.10.0", "ehos_granted" => "2026-11-28T11:30:00Z"}
    config = %{"durable_name" => "ledger", "metadata" => given}
    newer = %{"_nats.ver" => "2.11.0", "_nats.level" => "1"}

    mock_requests([
      {"$JS.API.CONSUMER.CREATE.billing.ledger", nil,
       %{"config" => %{"metadata" => Map.put(newer, "ehos_granted", "2026-11-28T11:30:00Z")}}},
      {"$JS.API.CONSUMER.CREATE.billing.ledger", nil, %{"config" => %{"metadata" => newer}}}
    ])

    assert JetStream.update_consumer(self(), "billing", config) == :ok

    assert JetStream.update_consumer(self(), "billing", config) ==
             {:error,
              "NATS changed the consumer ledger of billing without its metadata: NATS 2.10 or later keeps it"}
  end

  # #2123: a reader that needs no count of each subject asks for none, so NATS counts none.
  test "reads a stream with no subjects filter when none is given" do
    info = %{"config" => %{"max_age" => 1}, "state" => %{"first_seq" => 1, "messages" => 3}}
    mock_requests([{"$JS.API.STREAM.INFO.EHOS_PARKED", "", info}])

    assert JetStream.stream_info(self(), "EHOS_PARKED") == {:ok, info}
  end

  defp expect_connect do
    connection = spawn(fn -> Process.sleep(:infinity) end)
    test = self()

    expect(ConnectorMock, :connect, fn settings ->
      send(test, {:connected_as, settings.jwt})
      send(test, {:inbox, settings.inbox_prefix})
      {:ok, connection}
    end)

    connection
  end

  defp mock_requests(replies) do
    for {subject, body, reply} <- replies do
      expect(ConnectorMock, :request, fn _connection, ^subject, sent, 5_000 ->
        assert body in [nil, sent]
        answered(reply)
      end)
    end
  end

  defp answered(:timeout), do: {:error, :timeout}
  defp answered(reply), do: {:ok, Jason.encode!(reply)}
end
