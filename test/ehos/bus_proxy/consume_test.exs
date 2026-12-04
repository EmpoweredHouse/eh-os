defmodule Ehos.BusProxy.ConsumeTest do
  # D-206's proxy confirmation, consuming: a fetch for a name or an engine consumer not granted is
  # refused, one poll at a time is served per durable consumer, a wait is at most 30 seconds, and
  # an acknowledgement reaches NATS only for the proxy's own consumers (D-210).
  use ExUnit.Case, async: true

  import Ehos.BusProxyFixtures
  import Hammox
  import Plug.Test

  alias Ehos.BusProxy.{Config, NatsMock, Router}

  @moduletag evidence: "D-206"

  @consumer "billing.ledger:inbox:refunds"
  @name "office.refund_paid.v1"
  @durable "billing_soffice_drefund__paid_dv1_sbilling_dledger_cinbox_crefunds"
  @next "$JS.API.CONSUMER.MSG.NEXT.office.#{@durable}"

  setup :verify_on_exit!

  setup do
    proxy = proxy()
    %{proxy: proxy, inbox: Config.inbox_prefix(proxy.config) <> "fetch."}
  end

  test "hands out what the consumer holds now, with each message's ack", c do
    mock_subscribe(c.inbox)
    mock_unsubscribe()

    expect(NatsMock, :publish, fn :bus_proxy_test_connection, @next, request, inbox ->
      assert Jason.decode!(request) == %{"batch" => 5, "no_wait" => true}
      deliver(inbox, delivered("1"))
      deliver(inbox, delivered("2"))
      deliver(inbox, %{topic: inbox, body: "", status: "404"})
      :ok
    end)

    assert fetch(c.proxy, %{"max_messages" => 5}) ==
             {200, %{"messages" => [message("1"), message("2")]}}
  end

  test "with nothing there, waits for the first message, and answers none when the wait ends",
       c do
    mock_subscribe(c.inbox)
    mock_unsubscribe()

    expect(NatsMock, :publish, 2, fn _connection, @next, request, inbox ->
      case Jason.decode!(request) do
        %{"no_wait" => true} ->
          deliver(inbox, %{topic: inbox, body: "", status: "404"})

        %{"batch" => 1, "expires" => 2_000_000_000} ->
          deliver(inbox, delivered("3"))
      end

      :ok
    end)

    assert fetch(c.proxy, %{"wait_ms" => 2_000}) == {200, %{"messages" => [message("3")]}}

    mock_subscribe(c.inbox)
    mock_unsubscribe()

    expect(NatsMock, :publish, 2, fn _connection, @next, request, inbox ->
      status = if Jason.decode!(request)["no_wait"], do: "404", else: "408"
      deliver(inbox, %{topic: inbox, body: "", status: status})
      :ok
    end)

    assert fetch(c.proxy, %{"wait_ms" => 2_000}) == {200, %{"messages" => []}}
  end

  test "refuses a consumer or a name the configuration does not hold, and asks NATS nothing", c do
    expect(NatsMock, :subscribe, 0, fn _, _ -> {:ok, 1} end)

    assert fetch(c.proxy, %{"consumer" => "billing.ledger:inbox:other"}) ==
             refusal(
               403,
               "not_granted",
               "billing.ledger:inbox:other is not granted office.refund_paid.v1 for this application here"
             )

    assert {403, %{"error" => %{"reason" => "not_granted"}}} =
             fetch(c.proxy, %{"name" => "office.refund_voided.v1"})

    long = String.duplicate("x", 10_000)

    assert fetch(c.proxy, %{"consumer" => long}) ==
             refusal(
               403,
               "not_granted",
               "#{String.duplicate("x", 64)}… is not granted office.refund_paid.v1 for this application here"
             )
  end

  test "refuses a wait over 30 seconds and a batch over 100 messages", c do
    for given <- [%{"wait_ms" => 30_001}, %{"max_messages" => 101}, %{"max_messages" => 0}] do
      assert fetch(c.proxy, given) ==
               refusal(400, "invalid", "max_messages is 1 to 100, and wait_ms 0 to 30000")
    end

    assert post(c.proxy, "/v1/fetch", %{"consumer" => @consumer}) ==
             refusal(400, "invalid", "a fetch names a consumer and a name, each a string")
  end

  test "serves one poll at a time for a durable consumer", c do
    test = self()

    poll =
      Task.async(fn ->
        Registry.register(c.proxy.polls, %{stream: "office", durable: @durable}, nil)
        send(test, :polling)
        receive do: (:done -> :ok)
      end)

    assert_receive :polling

    assert fetch(c.proxy, %{}) ==
             refusal(
               503,
               "busy",
               "a fetch for this consumer and name is already in progress; try again"
             )

    send(poll.pid, :done)
    Task.await(poll)

    mock_subscribe(c.inbox)
    mock_unsubscribe()

    expect(NatsMock, :publish, fn _connection, @next, _request, inbox ->
      deliver(inbox, %{topic: inbox, body: "", status: "404"})
      :ok
    end)

    assert fetch(c.proxy, %{"wait_ms" => 0}) == {200, %{"messages" => []}}
    assert Registry.lookup(c.proxy.polls, %{stream: "office", durable: @durable}) == []
  end

  # D-216: what the operator delivers again to this consumer alone comes on its own subject.
  # Its id is apart from JetStream's, which would take a second delivery again as a repeat.
  test "hands out a message delivered again under the name the fetch asked for, and its id", c do
    mock_subscribe(c.inbox)
    mock_unsubscribe()

    again = %{
      delivered("6")
      | topic: "#{@name}.again.#{@durable}",
        headers: [
          {"ehos-key", "key-6"},
          {"ehos-correlation-id", "run-6"},
          {"ehos-parked-id", "event-6"}
        ]
    }

    expect(NatsMock, :publish, fn _connection, @next, _request, inbox ->
      deliver(inbox, again)
      :ok
    end)

    assert fetch(c.proxy, %{"max_messages" => 1}) == {200, %{"messages" => [message("6")]}}
  end

  @tag :capture_log
  test "terminates a message no proxy published, and leaves it out", c do
    mock_subscribe(c.inbox)
    mock_unsubscribe()

    expect(NatsMock, :publish, fn _connection, @next, _request, inbox ->
      deliver(inbox, %{delivered("4") | body: "not json"})
      deliver(inbox, delivered("5"))
      :ok
    end)

    expect(NatsMock, :publish, fn _connection,
                                  "$JS.ACK.office." <> _ = ack,
                                  "+TERM " <> _reason,
                                  nil ->
      assert ack == ack("4")
      :ok
    end)

    assert fetch(c.proxy, %{"max_messages" => 2}) == {200, %{"messages" => [message("5")]}}
  end

  test "answers an error a new try corrects when JetStream cannot serve the pull, once it gave none",
       c do
    mock_subscribe(c.inbox)
    mock_unsubscribe()

    expect(NatsMock, :publish, 2, fn _connection, @next, request, inbox ->
      if Jason.decode!(request)["no_wait"],
        do: deliver(inbox, %{topic: inbox, body: "", status: "404"}),
        else: deliver(inbox, %{topic: inbox, body: "", status: "409"})

      :ok
    end)

    assert fetch(c.proxy, %{"wait_ms" => 2_000}) ==
             refusal(503, "unavailable", "NATS did not answer; try again")

    # What JetStream gave before it stopped is handed out: unacknowledged, it comes again.
    mock_subscribe(c.inbox)
    mock_unsubscribe()

    expect(NatsMock, :publish, fn _connection, @next, _request, inbox ->
      deliver(inbox, delivered("1"))
      deliver(inbox, %{topic: inbox, body: "", status: "409"})
      :ok
    end)

    assert fetch(c.proxy, %{"max_messages" => 5}) == {200, %{"messages" => [message("1")]}}
  end

  test "answers an error a new try corrects when the consumer is not there or NATS is not", c do
    mock_subscribe(c.inbox)
    mock_unsubscribe()

    expect(NatsMock, :publish, fn _connection, @next, _request, inbox ->
      deliver(inbox, %{topic: inbox, body: "", status: "503"})
      :ok
    end)

    assert fetch(c.proxy, %{}) == refusal(503, "unavailable", "NATS did not answer; try again")

    expect(NatsMock, :subscribe, fn _connection, _inbox -> {:error, :not_connected} end)

    assert fetch(c.proxy, %{}) == refusal(503, "unavailable", "NATS did not answer; try again")

    # A pull that brings neither a message nor a status by its deadline.
    mock_subscribe(c.inbox)
    mock_unsubscribe()
    expect(NatsMock, :publish, fn _connection, @next, _request, _inbox -> :ok end)

    assert fetch(c.proxy, %{"wait_ms" => 0}) ==
             refusal(503, "unavailable", "NATS did not answer; try again")
  end

  test "passes an acknowledgement of its own consumers to NATS, once NATS confirms it", c do
    expect(NatsMock, :request, fn :bus_proxy_test_connection, subject, "+ACK", [], 5_000 ->
      assert subject == ack("1")
      {:ok, ""}
    end)

    assert post(c.proxy, "/v1/ack", %{"ack" => ack("1")}) == {200, %{}}

    domain = "$JS.ACK.hub.ACCHASH.office.#{@durable}.1.7.7.1700000000000000000.0.token"

    expect(NatsMock, :request, fn _connection, ^domain, "+ACK", [], 5_000 -> {:ok, ""} end)

    assert post(c.proxy, "/v1/ack", %{"ack" => domain}) == {200, %{}}

    expect(NatsMock, :request, fn _connection, _subject, "+ACK", [], 5_000 ->
      {:error, :timeout}
    end)

    assert post(c.proxy, "/v1/ack", %{"ack" => ack("1")}) ==
             refusal(503, "unavailable", "NATS did not answer; try again")
  end

  test "refuses an acknowledgement of another consumer, or a subject that is no acknowledgement",
       c do
    expect(NatsMock, :request, 0, fn _, _, _, _, _ -> {:ok, ""} end)

    for ack <- [
          "$JS.ACK.office.office_sother.1.7.7.1700000000000000000.0",
          "$JS.ACK.billing.#{@durable}.1.7.7.1700000000000000000.0",
          "$JS.ACK.office.#{@durable}.*.7.7.1700000000000000000.0",
          # Another consumer's pair first, this proxy's where an 11-token form would read it.
          "$JS.ACK.office.office_sother.office.#{@durable}.1.1.1.1.1",
          "$JS.ACK.hub.ACCHASH.office.#{@durable}.1.7.7.1700000000000000000.0.token.more",
          "$JS.ACK.office.#{@durable}"
        ] do
      assert post(c.proxy, "/v1/ack", %{"ack" => ack}) ==
               refusal(
                 403,
                 "not_granted",
                 "the acknowledgement is not of a message of this application's consumers"
               )
    end

    for ack <- ["billing.invoice_issued.v1", "$JS.API.STREAM.DELETE.office", 7] do
      assert {400, %{"error" => %{"reason" => "invalid"}}} =
               post(c.proxy, "/v1/ack", %{"ack" => ack})
    end
  end

  test "answers its probes, ready only while connected to NATS", c do
    expect(NatsMock, :connected?, fn :bus_proxy_test_connection -> true end)
    assert get(c.proxy, "/health/ready") == {200, "ok"}

    expect(NatsMock, :connected?, fn :bus_proxy_test_connection -> false end)
    assert get(c.proxy, "/health/ready") == {503, "not connected to NATS"}

    assert get(c.proxy, "/health/live") == {200, "ok"}

    assert post(c.proxy, "/v2/publish", %{}) ==
             refusal(404, "not_found", "no such route; the routes are under /v1")
  end

  defp delivered(n) do
    %{
      topic: @name,
      body: Jason.encode!(%{"refund_id" => "ref-#{n}"}),
      reply_to: ack(n),
      headers: [
        {"nats-msg-id", "event-#{n}"},
        {"ehos-key", "key-#{n}"},
        {"ehos-correlation-id", "run-#{n}"}
      ]
    }
  end

  defp message(n) do
    %{
      "id" => "event-#{n}",
      "key" => "key-#{n}",
      "name" => @name,
      "correlation_id" => "run-#{n}",
      "payload" => %{"refund_id" => "ref-#{n}"},
      "ack" => ack(n)
    }
  end

  defp ack(n), do: "$JS.ACK.office.#{@durable}.1.#{n}.#{n}.1700000000000000000.0"

  # The subscription is the inbox's own subject, so a delivery names it as gnat's `sid` would.
  defp deliver(inbox, message), do: send(self(), {:msg, Map.put(message, :sid, inbox)})

  defp fetch(proxy, given) do
    post(proxy, "/v1/fetch", Map.merge(%{"consumer" => @consumer, "name" => @name}, given))
  end

  defp refusal(status, reason, message),
    do: {status, %{"error" => %{"reason" => reason, "message" => message}}}

  defp post(proxy, path, body) do
    conn =
      :post
      |> conn(path, Jason.encode!(body))
      |> Plug.Conn.put_req_header(
        "content-length",
        Integer.to_string(byte_size(Jason.encode!(body)))
      )
      |> Router.call(Router.init(proxy))

    {conn.status, Jason.decode!(conn.resp_body)}
  end

  defp get(proxy, path) do
    conn = :get |> conn(path) |> Router.call(Router.init(proxy))
    {conn.status, conn.resp_body}
  end

  defp mock_subscribe(prefix) do
    expect(NatsMock, :subscribe, fn :bus_proxy_test_connection, inbox ->
      assert String.starts_with?(inbox, prefix)
      {:ok, inbox}
    end)
  end

  defp mock_unsubscribe do
    expect(NatsMock, :unsubscribe, fn :bus_proxy_test_connection, _subscription -> :ok end)
  end
end
