defmodule Ehos.BusProxy.PublishTest do
  # D-206's proxy confirmation, publishing: a batch with a name or a field not approved, or a message
  # over 256 KiB, is refused whole; a missing stream or a silent server is an error a new try
  # corrects (D-210).
  use ExUnit.Case, async: true

  import Ehos.BusProxyFixtures
  import Hammox
  import Plug.Test

  alias Ehos.BusProxy.{NatsMock, Publish, Router}

  @moduletag evidence: "D-206"

  setup :verify_on_exit!

  setup do
    %{proxy: proxy()}
  end

  test "publishes each message with its id as Nats-Msg-Id, once JetStream acknowledged each", c do
    test = self()

    expect(NatsMock, :request, 2, fn :bus_proxy_test_connection, subject, body, headers, 5_000 ->
      send(test, {:published, subject, Jason.decode!(body), headers})
      {:ok, ~s({"stream":"billing","seq":1})}
    end)

    assert post(c.proxy, "/v1/publish", %{"messages" => [message("1"), message("2")]}) ==
             {200, %{"published" => 2}}

    for id <- ["1", "2"] do
      assert_received {:published, "billing.invoice_issued.v1", %{"invoice_id" => "inv-" <> ^id},
                       [
                         {"Nats-Msg-Id", "event-" <> ^id},
                         {"Ehos-Key", "key-" <> ^id},
                         {"Ehos-Correlation-Id", "run-1"}
                       ]}
    end
  end

  test "refuses the whole batch, publishing nothing, for a name or a field not approved", c do
    expect(NatsMock, :request, 0, fn _, _, _, _, _ -> {:ok, "{}"} end)

    assert post(c.proxy, "/v1/publish", %{
             "messages" => [message("1"), %{message("2") | "name" => "billing.invoice_voided.v1"}]
           }) ==
             refusal(
               403,
               "not_approved",
               "message 1: billing.invoice_voided.v1 is not approved for this application here"
             )

    assert post(c.proxy, "/v1/publish", %{
             "messages" => [put_in(message("1"), ["payload", "customer_email"], "a@example.com")]
           }) ==
             refusal(
               403,
               "not_approved",
               ~s(message 0: the field "customer_email" is not approved for billing.invoice_issued.v1)
             )

    # Another application's name, even one this application's consumers take.
    assert {403, %{"error" => %{"reason" => "not_approved"}}} =
             post(c.proxy, "/v1/publish", %{
               "messages" => [%{message("1") | "name" => "office.refund_paid.v1"}]
             })
  end

  test "refuses a batch over 100 messages, a message over 256 KiB and a body over its bound", c do
    expect(NatsMock, :request, 0, fn _, _, _, _, _ -> {:ok, "{}"} end)

    assert post(c.proxy, "/v1/publish", %{"messages" => for(i <- 1..101, do: message("#{i}"))}) ==
             refusal(
               413,
               "too_many",
               "a batch holds at most 100 messages; publish it in smaller batches"
             )

    large = put_in(message("1"), ["payload", "total"], String.duplicate("x", 256 * 1024))

    assert post(c.proxy, "/v1/publish", %{"messages" => [large]}) ==
             refusal(
               413,
               "too_large",
               "message 0: a message, its payload and headers, is at most 256 KiB"
             )

    body = String.duplicate(" ", Publish.max_body_bytes() + 1)

    assert {413, %{"error" => %{"reason" => "too_large"}}} =
             post_raw(c.proxy, "/v1/publish", body)
  end

  test "takes a message of 256 KiB with its headers as NATS frames them, and refuses a byte more",
       c do
    mock_request({:ok, ~s({"stream":"billing","seq":1})})

    # `NATS/1.0\r\n`, the three headers as `name: value\r\n`, and the closing `\r\n`.
    headers = 10 + (11 + 7 + 4) + (8 + 5 + 4) + (19 + 5 + 4) + 2
    empty = byte_size(Jason.encode!(%{"invoice_id" => "inv-1", "total" => ""}))
    fitting = put_in(message("1"), ["payload", "total"], filler(256 * 1024 - headers - empty))

    assert post(c.proxy, "/v1/publish", %{"messages" => [fitting]}) == {200, %{"published" => 1}}

    over = update_in(fitting, ["payload", "total"], &(&1 <> "x"))

    assert post(c.proxy, "/v1/publish", %{"messages" => [over]}) ==
             refusal(
               413,
               "too_large",
               "message 0: a message, its payload and headers, is at most 256 KiB"
             )
  end

  test "refuses a batch it cannot read, saying what a message must hold", c do
    for body <- [%{}, %{"messages" => []}, %{"messages" => "all"}] do
      assert {400, %{"error" => %{"reason" => "invalid"}}} = post(c.proxy, "/v1/publish", body)
    end

    assert post(c.proxy, "/v1/publish", %{"messages" => [Map.delete(message("1"), "key")]}) ==
             refusal(
               400,
               "invalid",
               "message 0: a message holds id, key, name and correlation_id, each a string, and payload, a JSON object"
             )

    assert post(c.proxy, "/v1/publish", %{"messages" => [%{message("1") | "id" => "a b"}]}) ==
             refusal(
               400,
               "invalid",
               "message 0: id must be 1 to 512 visible ASCII characters, with no space"
             )

    assert post_raw(c.proxy, "/v1/publish", "{") ==
             refusal(400, "invalid", "the body is not JSON")
  end

  test "refuses a body that does not say its length, or says more than the route takes, unread",
       c do
    expect(NatsMock, :request, 0, fn _, _, _, _, _ -> {:ok, "{}"} end)
    body = Jason.encode!(%{"messages" => [message("1")]})

    unsaid =
      :post
      |> conn("/v1/publish", body)
      |> Router.call(Router.init(c.proxy))

    assert {unsaid.status, Jason.decode!(unsaid.resp_body)} ==
             refusal(411, "length_required", "the body must say its length in content-length")

    assert Plug.Conn.get_resp_header(unsaid, "connection") == ["close"]

    chunked =
      :post
      |> conn("/v1/publish", body)
      |> Plug.Conn.put_req_header("transfer-encoding", "chunked")
      |> Plug.Conn.put_req_header("content-length", Integer.to_string(byte_size(body)))
      |> Router.call(Router.init(c.proxy))

    assert chunked.status == 411

    declared =
      :post
      |> conn("/v1/publish", body)
      |> Plug.Conn.put_req_header("content-length", "999999999")
      |> Router.call(Router.init(c.proxy))

    assert {declared.status, Jason.decode!(declared.resp_body)["error"]["reason"]} ==
             {413, "too_large"}
  end

  test "answers an error a new try corrects when a body does not arrive in time, over HTTP", c do
    proxy = %{c.proxy | body_ms: 300}

    server =
      start_supervised!(
        {Bandit, plug: {Router, proxy}, port: 0, ip: :loopback, startup_log: false}
      )

    {:ok, {_address, port}} = ThousandIsland.listener_info(server)

    {:ok, socket} = :gen_tcp.connect(~c"localhost", port, [:binary, active: false])

    :ok =
      :gen_tcp.send(
        socket,
        "POST /v1/publish HTTP/1.1\r\nhost: localhost\r\ncontent-type: application/json\r\n" <>
          "content-length: 100\r\n\r\n{\"messages\""
      )

    # The proxy closes the connection after its answer, which TCP may split.
    answer = received(socket, System.monotonic_time(:millisecond) + 5_000, "")
    :gen_tcp.close(socket)

    assert answer =~ "HTTP/1.1 503"
    assert answer =~ "connection: close"

    assert answer =~
             ~s({"error":{"message":"the body did not arrive in time; try again","reason":"unavailable"}})
  end

  test "refuses an integer too long for the runtime as a body it cannot read", c do
    body = ~s({"messages": [) <> String.duplicate("9", 5_000_000) <> "]}"

    assert post_raw(c.proxy, "/v1/publish", body) ==
             refusal(400, "invalid", "the body is not JSON")
  end

  test "refuses a body nested deeper than 32 levels before it decodes it", c do
    deep = put_in(message("1"), ["payload", "total"], nested(31))

    assert post(c.proxy, "/v1/publish", %{"messages" => [deep]}) ==
             refusal(400, "invalid", "the body nests deeper than 32 levels")

    # 1,000,000 levels, which would take hundreds of megabytes to decode.
    body = String.duplicate("[", 1_000_000) <> String.duplicate("]", 1_000_000)

    assert post_raw(c.proxy, "/v1/publish", body) ==
             refusal(400, "invalid", "the body nests deeper than 32 levels")
  end

  test "shows no more than the start of a long name it refuses", c do
    name = "billing." <> String.duplicate("x", 100_000) <> ".v1"

    assert {403, %{"error" => %{"message" => message}}} =
             post(c.proxy, "/v1/publish", %{"messages" => [%{message("1") | "name" => name}]})

    assert message ==
             "message 0: #{String.slice(name, 0, 64)}… is not approved for this application here"
  end

  test "answers an error a new try corrects when no stream takes the name or NATS does not answer",
       c do
    batch = %{"messages" => [message("1")]}

    mock_request({:error, :no_responders})

    assert post(c.proxy, "/v1/publish", batch) ==
             refusal(503, "unavailable", "no stream takes billing.invoice_issued.v1 yet")

    mock_request({:error, :timeout})

    assert post(c.proxy, "/v1/publish", batch) ==
             refusal(503, "unavailable", "NATS did not answer within 5 seconds")

    mock_request(
      {:ok, ~s({"error":{"code":503,"description":"JetStream system temporarily unavailable"}})}
    )

    assert post(c.proxy, "/v1/publish", batch) ==
             refusal(
               503,
               "unavailable",
               "JetStream did not take a message of billing.invoice_issued.v1: JetStream system temporarily unavailable"
             )
  end

  test "serves no more publishes at once than its bound, as an error a new try corrects", c do
    :atomics.put(c.proxy.publishing, 1, c.proxy.max_publishing)

    assert post(c.proxy, "/v1/publish", %{"messages" => [message("1")]}) ==
             refusal(503, "busy", "the proxy is serving as many publishes as it may; try again")

    assert :atomics.get(c.proxy.publishing, 1) == c.proxy.max_publishing
  end

  test "refuses a message larger than the NATS server takes, as an error a new try does not correct",
       c do
    mock_request({:error, :too_large})

    assert post(c.proxy, "/v1/publish", %{"messages" => [message("1")]}) ==
             refusal(
               413,
               "too_large",
               "a message of billing.invoice_issued.v1 is larger than the NATS server takes"
             )
  end

  defp nested(0), do: []
  defp nested(depth), do: [nested(depth - 1)]

  defp message(n) do
    %{
      "id" => "event-#{n}",
      "key" => "key-#{n}",
      "name" => "billing.invoice_issued.v1",
      "correlation_id" => "run-1",
      "payload" => %{"invoice_id" => "inv-#{n}", "total" => "10.00"}
    }
  end

  defp filler(bytes), do: String.duplicate("x", bytes)

  defp refusal(status, reason, message),
    do: {status, %{"error" => %{"reason" => reason, "message" => message}}}

  defp post(proxy, path, body), do: post_raw(proxy, path, Jason.encode!(body))

  defp post_raw(proxy, path, body) do
    conn =
      :post
      |> conn(path, body)
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Plug.Conn.put_req_header("content-length", Integer.to_string(byte_size(body)))
      |> Router.call(Router.init(proxy))

    {conn.status, Jason.decode!(conn.resp_body)}
  end

  defp received(socket, deadline, taken) do
    case :gen_tcp.recv(socket, 0, max(deadline - System.monotonic_time(:millisecond), 0)) do
      {:ok, more} -> received(socket, deadline, taken <> more)
      {:error, _closed_or_timeout} -> taken
    end
  end

  defp mock_request(answer) do
    expect(NatsMock, :request, fn _connection, _subject, _body, _headers, _timeout -> answer end)
  end
end
