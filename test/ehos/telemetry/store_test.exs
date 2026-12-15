defmodule Ehos.Telemetry.StoreTest do
  # The log store as EHOS asks it (D-94, D-97, #464): each request narrowed by the store to a
  # tenant and a stream, never by the query's text, and each reply bounded. Req.Test stands in for
  # VictoriaLogs, given to the implementation as its `plug:`.
  #
  # The implementation is called with that option, which no callback takes, so Hammox.Protect,
  # which wraps a callback's own arity, cannot wrap it.
  use ExUnit.Case, async: true

  alias Ehos.Telemetry.{Store, StoreImpl}

  @moduletag evidence: "D-94"
  @moduletag :capture_log

  setup do
    Ehos.SettingsStubs.real()
    Ehos.LogStore.stub_store_at()
  end

  @stream %{"ehos.application" => "office", "ehos.environment" => "staging"}
  @plug {Req.Test, Store}

  # The store answers `lines`, each one JSON object, in chunks of 64 KiB as a reply comes over the
  # network, and sends each request it gets to the test.
  defp store_answers(lines) do
    test = self()

    Req.Test.stub(Store, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:store, conn.request_path, conn.req_headers, URI.decode_query(body)})
      body = Enum.map_join(lines, "\n", &Jason.encode!/1)
      Enum.reduce_while(chunks(body), Plug.Conn.send_chunked(conn, 200), &send_chunk/2)
    end)
  end

  # The reader stops taking chunks at its bound.
  defp send_chunk(chunk, conn) do
    case Plug.Conn.chunk(conn, chunk) do
      {:ok, conn} -> {:cont, conn}
      {:error, _closed} -> {:halt, conn}
    end
  end

  defp chunks(<<chunk::binary-size(65_536), rest::binary>>), do: [chunk | chunks(rest)]
  defp chunks(rest), do: [rest]

  defp line(time, message), do: %{"_time" => time, "_msg" => message, "_stream_id" => "x"}

  defp query(tenant \\ :applications, logsql \\ "*"),
    do: StoreImpl.query(tenant, @stream, logsql, plug: @plug)

  describe "a reading" do
    test "is asked within its tenant and stream, and gives the lines without the store's own fields" do
      store_answers([line("2026-10-13T10:00:01Z", "started"), line("2026-10-13T10:00:00Z", "up")])

      assert {:ok, [%{"_msg" => "started"} = first, %{"_msg" => "up"}], :whole} =
               query(:applications, "_time:>=2026-10-13T09:00:00Z | limit 101")

      refute Map.has_key?(first, "_stream_id")

      assert_received {:store, "/select/logsql/query", headers, form}
      assert {"accountid", "1"} in headers
      assert {"projectid", "0"} in headers
      assert {"authorization", "Basic " <> Base.encode64("governance:test-password")} in headers

      assert form == %{
               "query" => "_time:>=2026-10-13T09:00:00Z | limit 101",
               "extra_stream_filters" =>
                 ~s({ehos.application="office",ehos.environment="staging"})
             }
    end

    test "of EHOS's own lines is asked in its own tenant" do
      store_answers([])
      assert query(:platform) == {:ok, [], :whole}
      assert_received {:store, _path, headers, _form}
      assert {"accountid", "2"} in headers
    end

    test "keeps a stream value from ending the filter" do
      store_answers([])
      stream = %{"ehos.application" => ~s(x",ehos.application="billing)}
      assert StoreImpl.query(:applications, stream, "*", plug: @plug) == {:ok, [], :whole}
      assert_received {:store, _path, _headers, form}
      assert form["extra_stream_filters"] == Store.stream_filter(stream)
      assert form["extra_stream_filters"] =~ ~s(\\")
    end

    test "stops at 4 MiB, keeps the whole lines read by then, and says it was cut" do
      # Some 4.5 MiB of lines, newest first, each with a field of 15 KiB.
      lines =
        for second <- 0..299 do
          "2026-10-13T10:00:00Z"
          |> line("x#{second}")
          |> Map.put("payload", String.duplicate("y", 15_000))
        end

      store_answers(lines)

      assert {:ok, read, :cut} = query()
      # About 4 MiB of them: the bound is passed by at most the chunk that passed it.
      assert length(read) in 270..300

      assert Enum.map(read, & &1["_msg"]) ==
               Enum.map(Enum.take(lines, length(read)), & &1["_msg"])
    end

    test "is cut with no line when the first passes the bound" do
      store_answers([
        "2026-10-13T10:00:00Z"
        |> line("x")
        |> Map.put("payload", String.duplicate("y", 5_000_000))
      ])

      assert query() == {:ok, [], :cut}
    end

    test "cuts every field at 16 KiB, never in the middle of a character" do
      long = String.duplicate("é", 10_000)
      store_answers([line("2026-10-13T10:00:00Z", long)])

      assert {:ok, [%{"_msg" => message}], :whole} = query()
      assert byte_size(message) <= 16 * 1024
      assert String.valid?(message)
      assert String.starts_with?(long, message)
    end

    test "the store refuses is invalid" do
      Req.Test.stub(Store, &Plug.Conn.send_resp(&1, 400, "cannot parse"))
      assert query() == {:error, {:invalid, ["the log store does not take this query"]}}
    end

    test "is unavailable when the store does not answer, or answers anything but lines" do
      Req.Test.stub(Store, &Req.Test.transport_error(&1, :econnrefused))
      assert query() == {:error, :unavailable}

      Req.Test.stub(Store, &Plug.Conn.send_resp(&1, 503, "busy"))
      assert query() == {:error, :unavailable}
    end
  end

  describe "a tail" do
    test "is asked within its tenant and stream, from its offset, and its reply comes as messages" do
      store_answers([line("2026-10-13T10:00:00Z", "a new line")])

      assert {:ok, tail} = StoreImpl.tail(:applications, @stream, "*", 300, plug: @plug)

      assert_received {:store, "/select/logsql/tail", headers, form}
      assert {"accountid", "1"} in headers
      assert {"projectid", "0"} in headers

      assert form == %{
               "query" => "*",
               "extra_stream_filters" =>
                 ~s({ehos.application="office",ehos.environment="staging"}),
               "start_offset" => "300s"
             }

      assert Store.line(received(tail)) == %{
               "_time" => "2026-10-13T10:00:00Z",
               "_msg" => "a new line"
             }
    end

    test "reads its own messages only, and nothing once cancelled" do
      store_answers([line("2026-10-13T10:00:00Z", "a new line")])
      {:ok, tail} = StoreImpl.tail(:applications, @stream, "*", 0, plug: @plug)
      assert_received {:store, "/select/logsql/tail", _headers, _form}

      assert StoreImpl.read_tail(tail, {:store, "not the tail's"}) == :unknown
      assert StoreImpl.cancel_tail(tail) == :ok
      # The reply had come whole; cancelling dropped what was waiting of it.
      refute_received _message
    end

    test "is unavailable when the store does not answer, or answers anything but lines" do
      Req.Test.stub(Store, &Req.Test.transport_error(&1, :econnrefused))
      assert StoreImpl.tail(:applications, @stream, "*", 0, plug: @plug) == {:error, :unavailable}

      Req.Test.stub(Store, &Plug.Conn.send_resp(&1, 503, "busy"))
      assert StoreImpl.tail(:applications, @stream, "*", 0, plug: @plug) == {:error, :unavailable}
    end
  end

  # #464: an installation that keeps no logs has no store, and nothing is asked.
  test "is unavailable, asking nothing, where the installation keeps no logs" do
    mock_no_store()
    Req.Test.stub(Store, fn _conn -> flunk("the store was asked") end)

    assert query() == {:error, :unavailable}
    assert StoreImpl.tail(:applications, @stream, "*", 0, plug: @plug) == {:error, :unavailable}
  end

  # #1458: a redirect to another host would send it the query, the stream and the tenant.
  test "a redirect is not followed, for a reading or a tail" do
    test = self()

    Req.Test.stub(Store, fn conn ->
      send(test, {:asked, conn.request_path})

      conn
      |> Plug.Conn.put_resp_header("location", "https://elsewhere.example" <> conn.request_path)
      |> Plug.Conn.send_resp(307, "")
    end)

    assert query() == {:error, :unavailable}
    assert_received {:asked, "/select/logsql/query"}
    refute_received {:asked, _path}

    assert StoreImpl.tail(:applications, @stream, "*", 0, plug: @plug) == {:error, :unavailable}
    assert_received {:asked, "/select/logsql/tail"}
    refute_received {:asked, _path}
  end

  test "takes no option that lifts a bound" do
    assert_raise ArgumentError, fn ->
      StoreImpl.query(:applications, @stream, "*", receive_timeout: 60_000)
    end

    assert_raise ArgumentError, fn ->
      StoreImpl.tail(:applications, @stream, "*", 0, retry: :transient)
    end
  end

  test "a line that is not one JSON object is none" do
    assert Store.line("not json") == nil
    assert Store.line("[1]") == nil
  end

  # The body of a tail's reply, as the follower reads it.
  defp received(tail, body \\ "") do
    receive do
      message ->
        case StoreImpl.read_tail(tail, message) do
          {:ok, parts} ->
            body = Enum.reduce(parts, body, &part/2)
            if :done in parts, do: body, else: received(tail, body)

          _other ->
            received(tail, body)
        end
    after
      1_000 -> flunk("the tail's reply did not come")
    end
  end

  defp part({:data, data}, body), do: body <> data
  defp part(_other, body), do: body

  defp mock_no_store, do: Hammox.stub(Ehos.Telemetry.SettingsMock, :store, fn -> nil end)
end
