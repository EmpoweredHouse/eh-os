defmodule Ehos.SignIn.ClientDocumentTest do
  # D-214: an AI assistant's client document, fetched from the URL the installation lists, bounded:
  # no redirect, a body of at most 5 KiB, kept as long as Cache-Control says between a minute and a
  # day. Req.Test stands in for the client's host, given to the fetch as its `plug:`.
  use ExUnit.Case, async: true

  use Hammox.Protect,
    module: Ehos.SignIn.ClientDocumentImpl,
    behaviour: Ehos.SignIn.ClientDocument

  alias Ehos.SignIn.ClientDocument

  @moduletag evidence: "D-214"

  @url "https://assistant.example/client.json"
  @document %{"client_id" => @url, "redirect_uris" => ["https://assistant.example/cb"]}

  test "gives the document, kept for an hour without Cache-Control" do
    # Plug's own default asks for no caching; the client's host sends no header here.
    Req.Test.stub(ClientDocument, fn conn ->
      conn |> Plug.Conn.delete_resp_header("cache-control") |> Req.Test.json(@document)
    end)

    assert fetched() == {:ok, @document, 3_600_000}
  end

  test "Cache-Control sets how long it is kept, between a minute and a day" do
    for {max_age, kept_ms} <- [{"0", 60_000}, {"600", 600_000}, {"604800", 86_400_000}] do
      Req.Test.stub(ClientDocument, fn conn ->
        conn
        |> Plug.Conn.put_resp_header("cache-control", "public, max-age=" <> max_age)
        |> Req.Test.json(@document)
      end)

      assert fetched() == {:ok, @document, kept_ms}
    end
  end

  test "a redirect, another status, a body past 5 KiB or what is no JSON object gives no document" do
    for {respond, failure} <- [
          {fn conn ->
             conn
             |> Plug.Conn.put_resp_header("location", "https://elsewhere.example/client.json")
             |> Plug.Conn.send_resp(302, "")
           end, {:status, 302}},
          {&Plug.Conn.send_resp(&1, 404, ""), {:status, 404}},
          {&Plug.Conn.send_resp(&1, 200, String.duplicate(" ", 6_000)), :too_large},
          {&Req.Test.json(&1, ["not", "an", "object"]), :not_json},
          {&Plug.Conn.send_resp(&1, 200, "{not json"), :not_json}
        ] do
      Req.Test.stub(ClientDocument, respond)
      assert fetched() == {:error, failure}
    end
  end

  test "a host that does not answer gives no document" do
    Req.Test.stub(ClientDocument, &Req.Test.transport_error(&1, :econnrefused))
    assert fetched() == {:error, :unreachable}
  end

  # `receive_timeout` bounds each wait alone; a host that sends a byte at a time stays inside it.
  test "a host that answers too slowly gives no document, by a deadline on the whole fetch" do
    Req.Test.stub(ClientDocument, fn conn ->
      conn = Plug.Conn.send_chunked(conn, 200)

      Enum.reduce_while(1..100, conn, fn _byte, conn ->
        Process.sleep(20)

        case Plug.Conn.chunk(conn, " ") do
          {:ok, conn} -> {:cont, conn}
          {:error, _closed} -> {:halt, conn}
        end
      end)
    end)

    assert fetched(deadline_ms: 100) == {:error, :unreachable}
  end

  test "takes no option that lifts a bound" do
    assert_raise ArgumentError, fn -> fetched(receive_timeout: 60_000) end
    assert_raise ArgumentError, fn -> fetched(redirect: true) end
  end

  test "takes no proxy where the chart runs none" do
    assert ClientDocument.proxy_options(nil) == []
  end

  describe "through the egress proxy (D-125)" do
    # A proxy of the test's own, which reads what the fetch asks it and refuses the tunnel, as
    # Squid refuses a host it does not admit.
    setup do
      {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
      {:ok, port} = :inet.port(listener)
      test = self()

      spawn_link(fn ->
        with {:ok, socket} <- :gen_tcp.accept(listener),
             {:ok, request} <- :gen_tcp.recv(socket, 0, 10_000) do
          send(test, {:proxy_asked, request})
          _ = :gen_tcp.send(socket, "HTTP/1.1 403 Forbidden\r\ncontent-length: 0\r\n\r\n")
          :gen_tcp.close(socket)
        end
      end)

      on_exit(fn -> :gen_tcp.close(listener) end)
      %{port: port}
    end

    test "asks the proxy for a tunnel to the client's host, and no document comes of a refusal",
         c do
      options = ClientDocument.proxy_options("127.0.0.1:#{c.port}")

      assert fetch(@url, options) == {:error, :unreachable}
      assert_received {:proxy_asked, "CONNECT assistant.example:443 " <> _}
    end
  end

  # A fetch from Req.Test's stand-in for the client's host.
  defp fetched(opts \\ []), do: fetch(@url, Keyword.put(opts, :plug, {Req.Test, ClientDocument}))
end
