defmodule EhosWeb.BodyLimitsTest do
  # D-250's Confirmation, through the endpoint: every body is read up to 64 KiB; past it only an
  # API caller whose credential verifies reads on, up to 1 MiB, in one of the node's places, so
  # that callers without a credential hold at most 64 KiB each, and those with one at most two
  # large bodies on a node at once. A long-poll request is read up to 512 KiB (D-46). Not async:
  # the node's places are one registry.
  use EhosWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Ehos.AccountsFixtures
  import Hammox, only: [set_mox_global: 1]

  alias Ehos.Accounts.Scope
  alias Ehos.Credentials
  alias EhosWeb.Endpoint
  alias EhosWeb.LargeBodies
  alias EhosWeb.Plugs.LongPollBody

  @moduletag evidence: "D-250"

  @path "/api/v1/role-bindings"
  @past_default String.duplicate("x", 70_000)

  # Long-poll opens a session in a process of its own, which reads this test's mocks.
  setup :set_mox_global

  setup do
    person = person_fixture()
    Ehos.Authority.bind_member(person)
    {:ok, %{token: token}} = Credentials.issue(Scope.for_person(person), :ehos)
    %{token: token, person: person}
  end

  test "a caller whose credential verifies sends a JSON body up to 1 MiB, in a place it gives back",
       %{token: token} do
    padding = String.duplicate("x", 1_000_000)

    conn = fn -> send_json(token, %{"padding" => padding}) end |> Task.async() |> Task.await()

    assert conn.body_params["padding"] == padding
    # The place ends with the request's process, so the answer closes the connection.
    assert get_resp_header(conn, "connection") == ["close"]
    await_free()
  end

  test "a body within 64 KiB takes no place, while every place is held", %{token: token} do
    holders = hold_every_place()

    conn = send_json(token, %{"padding" => "small"})

    assert conn.body_params == %{"padding" => "small"}
    assert get_resp_header(conn, "connection") == []
    Enum.each(holders, &stop/1)
  end

  test "with every place held, a large body is answered 429 and the connection closes",
       %{token: token} do
    holders = hold_every_place()

    log =
      capture_log(fn ->
        conn = send_json(token, %{"padding" => @past_default})

        assert json_response(conn, 429) == %{
                 "error" => "too_many_calls",
                 "message" => "Too many calls. Try again in 15 seconds."
               }

        assert get_resp_header(conn, "retry-after") == ["15"]
        assert get_resp_header(conn, "connection") == ["close"]
      end)

    assert log =~
             "A large body to #{@path} was refused: the node reads those of holder-1, holder-2"

    Enum.each(holders, &stop/1)
  end

  test "without a credential, or with one that does not verify, a body past 64 KiB is refused 401" do
    # It is refused before it would take a place: with every place held, still 401, not 429.
    holders = hold_every_place()

    for authorization <- [[], [{"authorization", "Bearer not-a-credential"}]] do
      conn =
        build_conn()
        |> prepend_req_headers(authorization)
        |> post_json(%{"padding" => @past_default})

      assert %{"error" => _reason} = json_response(conn, 401)
      assert get_resp_header(conn, "connection") == ["close"]
    end

    Enum.each(holders, &stop/1)
  end

  test "past 1 MiB a body is too large, even from a caller whose credential verifies",
       %{token: token} do
    padding = String.duplicate("x", 1_048_576)

    assert {413, _headers, _body} =
             assert_error_sent(413, fn -> send_json(token, %{"padding" => padding}) end)

    # The request ran in this process, which still holds the place it read the body in.
    LargeBodies.release(:api)
    await_free()
  end

  test "a body past 64 KiB that does not say its length is too large, without a place",
       %{token: token} do
    holders = hold_every_place()

    assert_error_sent 413, fn ->
      build_conn()
      |> put_req_header("authorization", "Bearer #{token}")
      |> put_req_header("content-type", "application/json")
      |> post(@path, Jason.encode!(%{"padding" => @past_default}))
    end

    Enum.each(holders, &stop/1)
  end

  test "outside the API, a form past 64 KiB is too large, whoever sends it" do
    assert_error_sent 413, fn ->
      build_conn()
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> post("/people/log-in", "padding=" <> @past_default)
    end
  end

  test "a multipart body is too large past 64 KiB of fields, or with a file, whoever sends it" do
    field = ~s(Content-Disposition: form-data; name="padding"\r\n\r\n)
    file = ~s(Content-Disposition: form-data; name="file"; filename="a.txt"\r\n\r\n)

    assert_error_sent 413, fn -> send_part(field <> @past_default) end
    assert_error_sent 413, fn -> send_part(file <> "x") end
  end

  test "one credential holds one place at a time, so it cannot hold every place",
       %{token: token} do
    {:ok, %{"sub" => sub, "jti" => jti}} = Credentials.verify(token, "ehos")
    [holder] = hold_places(["#{sub} (credential #{jti})"])

    conn = send_json(token, %{"padding" => @past_default})

    assert json_response(conn, 429)["error"] == "too_many_calls"
    stop(holder)
  end

  test "another credential of the same subject takes the other place", %{token: token} do
    # As the replicas of a workload, or two pipelines, each with a credential of its own.
    {:ok, %{"sub" => sub}} = Credentials.verify(token, "ehos")
    [holder] = hold_places(["#{sub} (credential another)"])

    conn =
      fn -> send_json(token, %{"padding" => @past_default}) end |> Task.async() |> Task.await()

    assert conn.body_params["padding"] == @past_default
    stop(holder)
    await_free()
  end

  test "a body that says a length past 1 MiB is too large before it takes a place",
       %{token: token} do
    holders = hold_every_place()
    json = Jason.encode!(%{"padding" => @past_default})

    assert_error_sent 413, fn ->
      build_conn()
      |> put_req_header("authorization", "Bearer #{token}")
      |> put_req_header("content-type", "application/json")
      |> put_req_header("content-length", "2000000")
      |> post(@path, json)
    end

    Enum.each(holders, &stop/1)
  end

  test "a document past 64 KiB that does not say its length is refused for that",
       %{token: token} do
    conn =
      build_conn()
      |> put_req_header("authorization", "Bearer #{token}")
      |> put_req_header("content-type", "application/json")
      |> post("/api/v1/applications/manifests", Jason.encode!(%{"padding" => @past_default}))

    assert json_response(conn, 413) == %{
             "error" => "too_large",
             "message" => "A document past 65536 bytes must say its length in Content-Length."
           }
  end

  test "the connection closes after the answer to a body past 64 KiB that no route reads" do
    # Bandit would otherwise read what is left of it, up to 8 MB, to keep the connection open.
    for {headers, closes} <- [
          {[{"content-length", "70000"}], ["close"]},
          {[{"transfer-encoding", "chunked"}], ["close"]},
          {[{"content-length", "100"}], []}
        ] do
      conn =
        build_conn()
        |> prepend_req_headers([{"content-type", "application/octet-stream"} | headers])
        |> post(@path, "")

      assert json_response(conn, 401)["error"] == "missing"
      assert get_resp_header(conn, "connection") == closes
    end

    # A static file is served before the endpoint's own plugs run.
    conn =
      build_conn()
      |> put_req_header("content-length", "70000")
      |> get("/robots.txt")

    assert response(conn, 200)
    assert get_resp_header(conn, "connection") == ["close"]
  end

  test "a long-poll request at the bound is read: two of the WebSocket's largest messages", c do
    # The browser joins the messages a page sends at once into one request, a line each.
    assert LongPollBody.max_bytes() == 2 * 262_144
    token = open_long_poll(c.person)
    first = heartbeat("1", 262_143)
    second = heartbeat("2", 262_144)
    body = first <> "\n" <> second

    assert byte_size(body) == LongPollBody.max_bytes()

    assert body
           |> post_long_poll([{"content-length", "524288"}], token)
           |> json_response(200) == %{"status" => 200}

    # The socket decoded and answered both.
    %{"messages" => messages} =
      build_conn() |> get("/live/longpoll", vsn: "2.0.0", token: token) |> json_response(200)

    assert Enum.map(messages, &Jason.decode!/1) == [
             [nil, "1", "phoenix", "phx_reply", %{"status" => "ok", "response" => %{}}],
             [nil, "2", "phoenix", "phx_reply", %{"status" => "ok", "response" => %{}}]
           ]
  end

  test "a long-poll request past the bound, or that does not say its length, is refused unread" do
    for {name, headers} <- [
          {"past the bound", [{"content-length", "524289"}]},
          {"chunked", [{"transfer-encoding", "chunked"}]},
          {"chunked, with a length", [{"content-length", "5"}, {"transfer-encoding", "chunked"}]},
          {"no length", []},
          {"a repeated length", [{"content-length", "5"}, {"content-length", "5"}]},
          {"a malformed length", [{"content-length", "5, 5"}]},
          {"a negative length", [{"content-length", "-5"}]}
        ] do
      conn = post_long_poll("small", headers)

      assert json_response(conn, 413) == %{"status" => 413}, name
      assert get_resp_header(conn, "connection") == ["close"], name
      assert get_resp_header(conn, "x-content-type-options") == ["nosniff"], name
    end
  end

  test "a long-poll request that carries no body still opens a session, and one too large does not",
       c do
    path = "/live/longpoll?vsn=2.0.0"

    assert is_binary(open_long_poll(c.person))

    assert build_conn()
           |> put_req_header("content-length", "524289")
           |> get(path)
           |> json_response(413) == %{"status" => 413}
  end

  test "every long-poll path the endpoint serves is bounded" do
    for {path, _socket, options} <- Endpoint.__sockets__(), options[:longpoll] do
      conn =
        build_conn() |> put_req_header("content-length", "524289") |> post(path <> "/longpoll")

      assert json_response(conn, 413) == %{"status" => 413}, path
    end
  end

  test "a long-poll request past the bound is answered before its body arrives" do
    # Over a real connection: the client sends the headers alone, and waits.
    options = Keyword.merge(Endpoint.config(:http), port: 0, startup_log: false)
    server = start_supervised!({Bandit, [plug: Endpoint] ++ options})
    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])

    :ok =
      :gen_tcp.send(socket, [
        "POST /live/longpoll HTTP/1.1\r\nhost: localhost\r\n",
        "content-type: application/x-ndjson\r\ncontent-length: 7900000\r\n\r\n"
      ])

    assert "HTTP/1.1 413 " <> _rest = read_until_closed(socket)
  end

  # What the server sends until it closes the connection, which must be within five seconds.
  defp read_until_closed(socket, read \\ "") do
    case :gen_tcp.recv(socket, 0, 5_000) do
      {:ok, data} -> read_until_closed(socket, read <> data)
      {:error, :closed} -> read
    end
  end

  # Only a signed-in person opens a session (D-261).
  defp open_long_poll(person) do
    %{"status" => 410, "token" => token} =
      build_conn() |> log_in_person(person) |> get(~p"/") |> EhosWeb.LiveConnection.long_poll()

    token
  end

  # A message the socket answers itself, padded to `bytes`.
  defp heartbeat(ref, bytes) do
    message = &Jason.encode!([nil, ref, "phoenix", "heartbeat", %{"padding" => &1}])
    message.(String.duplicate("x", bytes - byte_size(message.(""))))
  end

  defp post_long_poll(body, headers, token \\ "none") do
    build_conn()
    |> prepend_req_headers([{"content-type", "application/x-ndjson"} | headers])
    |> post("/live/longpoll?" <> URI.encode_query(vsn: "2.0.0", token: token), body)
  end

  defp send_json(token, body) do
    build_conn()
    |> put_req_header("authorization", "Bearer #{token}")
    |> post_json(body)
  end

  defp send_part(part) do
    build_conn()
    |> put_req_header("content-type", "multipart/form-data; boundary=edge")
    |> post("/people/log-in", "--edge\r\n#{part}\r\n--edge--\r\n")
  end

  defp post_json(conn, body) do
    json = Jason.encode!(body)

    conn
    |> put_req_header("content-type", "application/json")
    |> put_req_header("content-length", Integer.to_string(byte_size(json)))
    |> post(@path, json)
  end

  # Places for a large API body, each held by a process of its own, as a body being read holds it.
  defp hold_every_place,
    do: hold_places(for n <- 1..LargeBodies.limit(:api), do: "holder-#{n}")

  defp hold_places(names) do
    test = self()

    for name <- names do
      pid =
        spawn_link(fn ->
          {:ok, _conn} = LargeBodies.hold(build_conn(), :api, name)
          send(test, :held)
          Process.sleep(:infinity)
        end)

      assert_receive :held
      pid
    end
  end

  # Every place is free: the registry drops a process's place once it learns the process ended.
  defp await_free(tries \\ 100) do
    held =
      for n <- 1..LargeBodies.limit(:api), do: LargeBodies.hold(build_conn(), :api, "test-#{n}")

    case Enum.find(held, &match?({:busy, _holders}, &1)) do
      nil ->
        LargeBodies.release(:api)

      {:busy, _holders} when tries > 0 ->
        Process.sleep(10)
        await_free(tries - 1)

      {:busy, holders} ->
        flunk("a place for a large API body is still held, by #{inspect(holders)}")
    end
  end

  defp stop(pid) do
    ref = Process.monitor(pid)
    Process.unlink(pid)
    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^ref, :process, ^pid, :killed}
  end
end
