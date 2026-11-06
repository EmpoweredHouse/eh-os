defmodule EhosWeb.LogTailTest do
  # D-97, #464: the API's tail of the logs as server-sent events, against a store whose tail
  # stays open: its events, its heartbeat, its end and why, resuming, and its refusals.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LogStore

  alias Ehos.Accounts.Scope
  alias Ehos.Authority.RoleBinding
  alias Ehos.Repo
  alias Ehos.Telemetry

  @moduletag evidence: "D-97"
  @moduletag :capture_log

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)
    staging = environment_fixture()
    production = environment_fixture()
    reader = person_fixture()

    binding =
      bind_role(
        reader,
        "ehos.application_administrator",
        {:application, application.id, staging.id}
      )

    # The implementation itself, at the address put below: a tail that stays open is a real
    # server's (Ehos.TailingStore).
    stub_log_store_over_http()

    mock_timings(600, 100, 1_000)
    mock_heartbeat(150)

    [%{"_time" => "2026-10-13T10:00:00.5Z", "_msg" => "a new line", "k8s.pod.name" => "p-1"}]
    |> Ehos.TailingStore.start!()
    |> stub_store_at()

    {:ok, %{token: token}} = ehos_credential(reader)

    %{
      conn: put_req_header(conn, "authorization", "Bearer #{token}"),
      reader: reader,
      binding: binding,
      tail: ~p"/api/v1/applications/#{application.name}/environments/#{staging.name}/logs/tail",
      other:
        ~p"/api/v1/applications/#{application.name}/environments/#{production.name}/logs/tail"
    }
  end

  test "sends each line as an event with its time, a heartbeat, and why it ended", c do
    conn = get(c.conn, c.tail, %{"grep" => "new"})

    assert conn.status == 200
    assert ["text/event-stream" <> _] = get_resp_header(conn, "content-type")
    assert get_resp_header(conn, "cache-control") == ["no-store"]

    assert conn.resp_body =~ "id: 2026-10-13T10:00:00.5Z\nevent: line\ndata: "

    [data] = Regex.run(~r/event: line\ndata: (.+)\n\n/, conn.resp_body, capture: :all_but_first)

    assert Jason.decode!(data) == %{
             "time" => "2026-10-13T10:00:00.5Z",
             "message" => "a new line",
             "fields" => %{"k8s.pod.name" => "p-1"}
           }

    assert conn.resp_body =~ ": keep-alive\n\n"
    assert String.ends_with?(conn.resp_body, "event: end\ndata: expired\n\n")

    assert_receive {:tail, "/select/logsql/tail", _headers, %{"query" => ~s(*"new"*)}}
  end

  test "ends with refused once the binding is removed (FM-20)", c do
    # Long enough that the hour, here three seconds, does not end it first.
    mock_timings(3_000, 100, 1_000)

    request = Task.async(fn -> get(c.conn, c.tail) end)
    assert_receive {:tail, _path, _headers, _form}, 2_000

    Repo.delete!(%RoleBinding{id: c.binding.id})

    conn = Task.await(request)
    assert String.ends_with?(conn.resp_body, "event: end\ndata: refused\n\n")
  end

  test "ends, saying so, when its tail goes without a word", c do
    [] |> Ehos.TailingStore.start!(stall: true, hold: 1_500) |> stub_store_at()
    mock_timings(600, 100, 200)

    conn = get(c.conn, c.tail)
    assert String.ends_with?(conn.resp_body, "event: end\ndata: unavailable\n\n")
  end

  test "resumes after the Last-Event-ID it is given, and sends no line it had", c do
    [
      %{"_time" => "2026-10-13T10:00:05Z", "_msg" => "had"},
      %{"_time" => "2026-10-13T10:00:05.000000001Z", "_msg" => "new"},
      %{"_msg" => "no time"}
    ]
    |> Ehos.TailingStore.start!()
    |> stub_store_at()

    conn = c.conn |> put_req_header("last-event-id", "2026-10-13T10:00:05Z") |> get(c.tail)

    refute conn.resp_body =~ ~s("message":"had")
    assert conn.resp_body =~ "id: 2026-10-13T10:00:05.000000001Z\nevent: line\n"
    # A line without a time has no id, which would clear the client's place.
    assert conn.resp_body =~ ~r/\n\nevent: line\ndata: \{[^\n]*"no time"/
  end

  test "takes back only an id it gave, a line's time as the store writes it", c do
    for id <- [
          "2026-10-13 10:00:05Z",
          "2026-10-13T10:00:05+00:00",
          "2026-10-13T10:00:05.1234567891Z"
        ] do
      _conn = c.conn |> put_req_header("last-event-id", id) |> get(c.tail)
      assert_receive {:tail, _path, _headers, %{"start_offset" => "0s"}}
    end
  end

  test "asks the store from a second before the Last-Event-ID it is given", c do
    at = DateTime.utc_now() |> DateTime.add(-60, :second) |> DateTime.to_iso8601()
    _conn = c.conn |> put_req_header("last-event-id", at) |> get(c.tail)

    assert_receive {:tail, _path, _headers, %{"start_offset" => offset}}
    assert offset in ["61s", "62s"]
  end

  test "refuses a fourth tail with 429, and another environment's with 403, as JSON", c do
    holder = spawn(fn -> Process.sleep(:infinity) end)
    scope = Scope.for_person(c.reader)
    target = c.tail |> String.split("/") |> then(&{Enum.at(&1, 4), Enum.at(&1, 6)})

    for _tail <- 1..3,
        do: {:ok, _follower} = Telemetry.follow(scope, target, %{}, subscriber: holder)

    assert %{"error" => "too_many_tails"} = c.conn |> get(c.tail) |> json_response(429)

    # Let go of the three, and wait for each to go, before the test's sandbox goes.
    :ok = Ehos.Followers.let_go(c.reader.id)

    Process.exit(holder, :kill)

    assert %{"error" => "forbidden"} = c.conn |> get(c.other) |> json_response(403)
  end

  # A tail of `lasts` milliseconds that asks again every `check_every` and gives the store
  # `answer_within` to begin its answer.
  defp mock_timings(lasts, check_every, answer_within) do
    Hammox.stub(Ehos.Telemetry.SettingsMock, :timings, fn ->
      %{lasts: lasts, check_every: check_every, answer_within: answer_within}
    end)
  end

  defp mock_heartbeat(every),
    do: Hammox.stub(Ehos.Telemetry.SettingsMock, :heartbeat, fn -> every end)
end
