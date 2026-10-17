defmodule EhosWeb.LogTailTest do
  # D-97, #464: the API's tail of the logs as server-sent events, against a store whose tail
  # stays open: its events, its heartbeat, its end and why, resuming, and its refusals.
  #
  # Not async: the store's address and the tail's bounds are the application's settings, set here
  # to a store of the test's own and to a tail of a fraction of a second.
  use EhosWeb.ConnCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Authority.RoleBinding
  alias Ehos.Credentials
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

    telemetry = Application.get_env(:ehos, Telemetry)
    follower = Application.get_env(:ehos, Telemetry.Follower)
    controller = Application.get_env(:ehos, EhosWeb.LogController)

    Application.put_env(:ehos, Telemetry.Follower,
      check_every: 100,
      lasts: 600,
      answer_within: 1_000
    )

    Application.put_env(:ehos, EhosWeb.LogController, heartbeat: 150)

    url =
      Ehos.TailingStore.start!([
        %{"_time" => "2026-10-13T10:00:00.5Z", "_msg" => "a new line", "k8s.pod.name" => "p-1"}
      ])

    Application.put_env(:ehos, Telemetry, Keyword.merge(telemetry, url: url, req_options: []))

    on_exit(fn ->
      Application.put_env(:ehos, Telemetry, telemetry)
      Application.put_env(:ehos, Telemetry.Follower, follower || [])
      Application.put_env(:ehos, EhosWeb.LogController, controller || [])
    end)

    {:ok, %{token: token}} = Credentials.issue(Scope.for_person(reader), :ehos)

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
    Application.put_env(:ehos, Telemetry.Follower,
      check_every: 100,
      lasts: 3_000,
      answer_within: 1_000
    )

    request = Task.async(fn -> get(c.conn, c.tail) end)
    assert_receive {:tail, _path, _headers, _form}, 2_000

    Repo.delete!(%RoleBinding{id: c.binding.id})

    conn = Task.await(request)
    assert String.ends_with?(conn.resp_body, "event: end\ndata: refused\n\n")
  end

  test "ends, saying so, when its tail goes without a word", c do
    telemetry = Application.get_env(:ehos, Telemetry)
    url = Ehos.TailingStore.start!([], stall: true, hold: 1_500)
    Application.put_env(:ehos, Telemetry, Keyword.put(telemetry, :url, url))

    Application.put_env(:ehos, Telemetry.Follower,
      check_every: 100,
      lasts: 600,
      answer_within: 200
    )

    conn = get(c.conn, c.tail)
    assert String.ends_with?(conn.resp_body, "event: end\ndata: unavailable\n\n")
  end

  test "resumes after the Last-Event-ID it is given, and sends no line it had", c do
    telemetry = Application.get_env(:ehos, Telemetry)

    url =
      Ehos.TailingStore.start!([
        %{"_time" => "2026-10-13T10:00:05Z", "_msg" => "had"},
        %{"_time" => "2026-10-13T10:00:05.000000001Z", "_msg" => "new"},
        %{"_msg" => "no time"}
      ])

    Application.put_env(:ehos, Telemetry, Keyword.put(telemetry, :url, url))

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
    for {follower, _value} <- Registry.lookup(Ehos.Telemetry.Followers, c.reader.id) do
      ref = Process.monitor(follower)
      Telemetry.unfollow(follower)
      assert_receive {:DOWN, ^ref, :process, ^follower, _reason}, 2_000
    end

    Process.exit(holder, :kill)

    assert %{"error" => "forbidden"} = c.conn |> get(c.other) |> json_response(403)
  end
end
