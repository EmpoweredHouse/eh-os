defmodule Ehos.EgressProxyTest do
  # D-125: the egress proxy's address, read once from the environment, and the options that
  # tunnel a request through it, the same for GitHub's keys and an assistant's client document.
  use ExUnit.Case, async: true

  alias Ehos.EgressProxy

  @moduletag evidence: "D-125"

  @url "https://host.example/document"

  doctest EgressProxy

  test "the options tunnel a request through the proxy, with TLS still verified inside" do
    [proxy: proxy] =
      EgressProxy.from_env!(%{
        "EHOS_EGRESS_PROXY" => "t-egress-proxy.ehos-system.svc.cluster.local:3128"
      })

    assert EgressProxy.request_options(proxy) == [
             connect_options: [
               proxy:
                 {:http, "t-egress-proxy.ehos-system.svc.cluster.local", 3128,
                  [transport_opts: [timeout: 5000], tunnel_timeout: 5000]}
             ]
           ]
  end

  describe "request/3" do
    test "sends the request as asked, and gives the answer with its body read" do
      test = self()

      Req.Test.stub(EgressProxy, fn conn ->
        send(test, {:asked, conn.method, Plug.Conn.get_req_header(conn, "accept")})

        conn
        |> Plug.Conn.put_resp_header("cache-control", "max-age=60")
        |> Req.Test.json(%{"answer" => 42})
      end)

      request = [method: :post, url: @url, headers: [accept: "application/json"], form: [a: 1]]

      assert {:ok, %Req.Response{status: 200, body: body} = response} =
               EgressProxy.request(request, 1_024, opts())

      assert body == ~s({"answer":42})
      assert Req.Response.get_header(response, "cache-control") == ["max-age=60"]
      assert_received {:asked, "POST", ["application/json"]}
    end

    test "a redirect is not followed" do
      test = self()

      Req.Test.stub(EgressProxy, fn conn ->
        send(test, :asked)

        conn
        |> Plug.Conn.put_resp_header("location", "https://elsewhere.example/")
        |> Plug.Conn.send_resp(302, "")
      end)

      assert {:ok, %Req.Response{status: 302, body: ""}} =
               EgressProxy.request([url: @url], 1_024, opts())

      assert_received :asked
      refute_received :asked
    end

    test "a body up to the bound is read, and one past it is not" do
      Req.Test.stub(EgressProxy, &Plug.Conn.send_resp(&1, 200, String.duplicate(" ", 1_024)))

      assert {:ok, %Req.Response{body: body}} = EgressProxy.request([url: @url], 1_024, opts())
      assert byte_size(body) == 1_024
      assert EgressProxy.request([url: @url], 1_023, opts()) == {:error, :too_large}
    end

    # `receive_timeout` bounds each wait alone; an answer a byte at a time stays inside it.
    test "an answer after the deadline is not waited for" do
      Req.Test.stub(EgressProxy, &dribble(&1, 100))

      assert EgressProxy.request([url: @url], 1_024, opts(deadline_ms: 100)) ==
               {:error, :timeout}
    end

    test "a request is not retried" do
      test = self()

      Req.Test.stub(EgressProxy, fn conn ->
        send(test, :asked)
        Plug.Conn.send_resp(conn, 503, "")
      end)

      assert {:ok, %Req.Response{status: 503}} = EgressProxy.request([url: @url], 1_024, opts())
      assert_received :asked
      refute_received :asked
    end

    test "a host that does not answer gives the transport's error" do
      Req.Test.stub(EgressProxy, &Req.Test.transport_error(&1, :econnrefused))

      assert EgressProxy.request([url: @url], 1_024, opts()) ==
               {:error, %Req.TransportError{reason: :econnrefused}}
    end

    test "takes no option that lifts a bound" do
      assert_raise ArgumentError, fn ->
        EgressProxy.request([url: @url], 1_024, opts(receive_timeout: 60_000))
      end

      assert_raise ArgumentError, fn ->
        EgressProxy.request([url: @url, redirect: true], 1_024, opts())
      end

      assert_raise ArgumentError, fn ->
        EgressProxy.request([url: @url, into: :self], 1_024, opts())
      end

      assert_raise ArgumentError, fn ->
        EgressProxy.request([url: @url], 1_024, opts(connect_options: [timeout: 60_000]))
      end

      assert_raise ArgumentError, fn ->
        EgressProxy.request([url: @url], 1_024, opts(deadline_ms: -1))
      end

      assert_raise ArgumentError, fn ->
        EgressProxy.request([method: :get], 1_024, opts())
      end

      secret =
        {:http, "proxy.example", 3128, [proxy_headers: [{"proxy-authorization", "fixture"}]]}

      error =
        assert_raise ArgumentError, fn ->
          EgressProxy.request([url: @url], 1_024,
            connect_options: [proxy: put_elem(secret, 0, :https)]
          )
        end

      refute Exception.message(error) =~ "fixture"
    end

    # The deadline a caller gives can only shorten the ten seconds.
    @tag timeout: 30_000
    test "a deadline past ten seconds is held to ten" do
      Req.Test.stub(EgressProxy, &dribble(&1, 600))
      started = System.monotonic_time(:millisecond)

      assert EgressProxy.request([url: @url], 1_024, opts(deadline_ms: 60_000)) ==
               {:error, :timeout}

      assert (System.monotonic_time(:millisecond) - started) in 10_000..11_000
    end

    # A proxy of the test's own that takes the connection and never answers, so the tunnel's
    # own timeout ends the request, not the deadline.
    @tag timeout: 30_000
    test "the proxy's address is taken, and its tunnel keeps a timeout of five seconds" do
      {:ok, listener} =
        :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])

      {:ok, port} = :inet.port(listener)
      on_exit(fn -> :gen_tcp.close(listener) end)

      spawn_link(fn ->
        {:ok, _socket} = :gen_tcp.accept(listener)
        Process.sleep(:infinity)
      end)

      lifted =
        {:http, "127.0.0.1", port, [transport_opts: [timeout: 60_000], tunnel_timeout: 60_000]}

      assert EgressProxy.request([url: @url], 1_024, connect_options: [proxy: lifted]) ==
               {:error, %Req.HTTPError{protocol: :http1, reason: {:proxy, :tunnel_timeout}}}
    end
  end

  test "an address that is not host:port stops the node, and the refusal does not repeat it" do
    for address <- [
          "",
          "proxy",
          ":3128",
          "proxy:http",
          "proxy:0",
          "proxy:3128:1",
          "proxy:70000",
          "proxy:+3128",
          "proxy:0003128",
          "pro xy:3128",
          "proxy/a:3128"
        ] do
      assert_raise ArgumentError, "EHOS_EGRESS_PROXY must be host:port", fn ->
        EgressProxy.from_env!(%{"EHOS_EGRESS_PROXY" => address})
      end
    end
  end

  # An answer of a byte every 20 ms, `bytes` of them.
  defp dribble(conn, bytes) do
    conn = Plug.Conn.send_chunked(conn, 200)

    Enum.reduce_while(1..bytes, conn, fn _byte, conn ->
      Process.sleep(20)

      case Plug.Conn.chunk(conn, " ") do
        {:ok, conn} -> {:cont, conn}
        {:error, _closed} -> {:halt, conn}
      end
    end)
  end

  # Req.Test's stand-in for the host behind the proxy.
  defp opts(more \\ []), do: Keyword.put(more, :plug, {Req.Test, EgressProxy})
end
