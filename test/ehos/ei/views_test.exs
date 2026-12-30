defmodule Ehos.Ei.ViewsTest do
  # A read of a view's rows through the role's listener, with the governance plane, the
  # application, the role's keys and the rate limit's counter mocked, on a synthetic view
  # (`Ehos.Ei.ViewsFixtures`). `Ehos.Ei.OpenApiTest` holds these answers to the role's API description.
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Hammox
  import Plug.Test

  alias Ehos.Ei.{
    ApplicationsMock,
    Bounded,
    Cursor,
    Endpoint,
    GovernanceMock,
    InFlight,
    KeysMock,
    Pseudonyms,
    Settings
  }

  alias Ehos.Ei.ViewsFixtures

  setup :verify_on_exit!

  @cursor_key String.duplicate("c", 32)
  @recipient %{id: ViewsFixtures.recipient(), name: "EI", pseudonym_generation: 1}
  @address "https://paper-mill.production.ehos.test"
  @path "/v1/views/production/paper-mill/plan_lines"
  @read_at "2026-12-22T02:00:03.902114Z"
  @settings %Settings{
    governance: "https://ehos-governance.ehos-system.svc:4444",
    governance_ca: "/etc/ehos/governance-ca/ca.crt",
    token_file: "/var/run/ehos/governance/token",
    issuer: "https://ehos.test",
    pseudonym_key_file: "/etc/ehos/ei-pseudonym/key",
    cursor_key_file: "/etc/ehos/ei-cursor/key"
  }

  setup do
    in_flight = :"ei_in_flight_#{System.unique_integer([:positive])}"
    start_supervised!(InFlight.child_spec(in_flight))
    stub(KeysMock, :pseudonym, fn -> ViewsFixtures.master() end)
    stub(KeysMock, :cursor, fn -> @cursor_key end)
    stub(Ehos.RateLimitMock, :hit, fn _key, _window, _limit, 1 -> {:allow, 1} end)

    %{
      in_flight: in_flight,
      opts: Endpoint.init(settings: @settings, rate: [requests: 600], in_flight: in_flight)
    }
  end

  test "reads a view whole, page by page, each page with the first page's readAt", c do
    mock_read(%{first: true, since: nil})
    mock_export([{"limit", "500"}], {:ok, 200, page([1], %{"next" => "app-1"})})

    first = get(c, @path)

    assert answer(first) ==
             {200,
              %{
                "format" => ViewsFixtures.format(),
                "readAt" => @read_at,
                "rows" => [json(ViewsFixtures.answered(1))],
                "removed" => [],
                "next" => :sealed
              }}

    mock_read(%{first: false, since: nil})
    mock_export([{"limit", "500"}, {"cursor", "app-1"}], {:ok, 200, page([2])})

    last = get(c, @path <> "?" <> URI.encode_query(cursor: body(first)["next"]))

    assert answer(last) ==
             {200,
              %{
                "format" => ViewsFixtures.format(),
                "readAt" => @read_at,
                "rows" => [json(ViewsFixtures.answered(2))],
                "removed" => [],
                "next" => nil
              }}
  end

  test "reads by changes from since, sent on byte for byte, and gives a removed key as its row's key",
       c do
    since = "2026-12-21T03:00:04.418211+01:00"
    mock_read(%{first: true, since: since})

    mock_export(
      [{"limit", "500"}, {"since", since}],
      {:ok, 200, page([1], %{"removed" => [[2]], "next" => "app-1"})}
    )

    first = get(c, @path <> "?" <> URI.encode_query(since: since))

    assert answer(first) ==
             {200,
              %{
                "format" => ViewsFixtures.format(),
                "readAt" => @read_at,
                "rows" => [json(ViewsFixtures.answered(1))],
                "removed" => [ViewsFixtures.answered(2).key],
                "next" => :sealed
              }}

    mock_read(%{first: false, since: nil})
    mock_export([{"limit", "500"}, {"cursor", "app-1"}], {:ok, 200, page([], %{"removed" => []})})

    last = get(c, @path <> "?" <> URI.encode_query(cursor: body(first)["next"]))

    assert answer(last) ==
             {200,
              %{
                "format" => ViewsFixtures.format(),
                "readAt" => @read_at,
                "rows" => [],
                "removed" => [],
                "next" => nil
              }}
  end

  test "a whole read whose application gives no date answers readAt null and removed [] on every page",
       c do
    mock_read(%{first: true, since: nil})

    mock_export(
      [{"limit", "500"}],
      {:ok, 200, page([1], %{"read_at" => nil, "next" => "app-1"}) |> Map.delete("removed")}
    )

    first = get(c, @path)
    assert {200, %{"readAt" => nil, "removed" => []}} = {first.status, body(first)}

    mock_read(%{first: false, since: nil})

    mock_export(
      [{"limit", "500"}, {"cursor", "app-1"}],
      {:ok, 200, page([2], %{"read_at" => nil})}
    )

    last = get(c, @path <> "?" <> URI.encode_query(cursor: body(first)["next"]))
    assert {200, %{"readAt" => nil, "removed" => [], "next" => nil}} = {last.status, body(last)}
  end

  test "an answer to since whose first page has no read_at is unknown_since", c do
    since = "2026-12-21T02:00:04Z"
    mock_read(%{first: true, since: since})
    mock_export([{"limit", "500"}, {"since", since}], {:ok, 200, page([1], %{"read_at" => nil})})

    assert answer(get(c, @path <> "?since=" <> since)) == refusal(409, :unknown_since)
  end

  test "the same cursor sent again, and again with a smaller limit, gives the page", c do
    sealed = sealed(%{})

    for limit <- [500, 500, 10] do
      mock_read(%{first: false, since: nil})

      mock_export(
        [{"limit", Integer.to_string(limit)}, {"cursor", "app-1"}],
        {:ok, 200, page([2])}
      )

      conn = get(c, @path <> "?" <> URI.encode_query(cursor: sealed, limit: limit))
      assert {conn.status, body(conn)["rows"]} == {200, [json(ViewsFixtures.answered(2))]}
    end
  end

  test "refuses a parameter it does not take before it asks EHOS", c do
    cursor = sealed(%{})

    for {query, code} <- [
          {[limit: 0], :invalid_view_limit},
          {[limit: 1_001], :invalid_view_limit},
          {[limit: "ten"], :invalid_view_limit},
          {[limit: "1.5"], :invalid_view_limit},
          {["limit[]": 5], :invalid_view_limit},
          {[since: "2026-12-21"], :invalid_since},
          {[since: "2026-12-21T02:00:04"], :invalid_since},
          {[since: "2026-12-21T02:00:04." <> String.duplicate("1", 50) <> "Z"], :invalid_since},
          {[since: "2026-12-21T02:00:04Z", cursor: cursor], :invalid_since},
          {[cursor: ""], :invalid_cursor},
          {[cursor: "not-a-cursor"], :invalid_cursor},
          {[cursor: String.duplicate("a", 8_193)], :invalid_cursor},
          {[cursor: Plug.Crypto.encrypt(String.duplicate("o", 32), "ehos-ei-cursor", %{})],
           :invalid_cursor},
          {[cursor: expired()], :invalid_cursor}
        ] do
      assert answer(get(c, @path <> "?" <> URI.encode_query(query))) == refusal(400, code),
             inspect(query)
    end

    # A query string the role cannot read is refused for what it is, not for a limit.
    assert answer(get(c, @path <> "?limit=%FF")) == refusal(400, :invalid_request)
    refute Endpoint.message(:invalid_request) == Endpoint.message(:invalid_view_limit)
  end

  test "refuses a cursor of another read, and of another format", c do
    for {members, status, code} <- [
          {%{recipient: "7c1d2e3f-4a5b-4c6d-8e9f-0a1b2c3d4e5f"}, 400, :invalid_cursor},
          {%{generation: 2}, 400, :invalid_cursor},
          {%{environment: "production-eu"}, 400, :invalid_cursor},
          {%{application: "billing"}, 400, :invalid_cursor},
          {%{view: "machines"}, 400, :invalid_cursor},
          {%{kind: "documents"}, 400, :invalid_cursor},
          {%{format: "sha256:older"}, 409, :format_changed}
        ] do
      mock_read(%{first: false, since: nil})
      conn = get(c, @path <> "?" <> URI.encode_query(cursor: sealed(members)))
      assert answer(conn) == refusal(status, code), inspect(members)
    end
  end

  test "answers the application's refusals as the role's", c do
    for {answered, status, code} <- [
          {{:ok, 503, %{"error" => "not_ready", "state" => "busy"}}, 503, {:not_ready, "busy"}},
          {{:ok, 503, %{"error" => "not_ready", "state" => "rebuilding"}}, 503,
           {:not_ready, "rebuilding"}},
          {{:ok, 503, %{"error" => "not_ready", "state" => "asleep"}}, 503,
           :application_unavailable},
          {{:ok, 409, %{"error" => "unknown_since"}}, 409, :unknown_since},
          {{:ok, 409, %{"error" => "format_changed"}}, 409, :format_changed},
          {{:ok, 400, %{"error" => "invalid_since"}}, 400, :invalid_since},
          {{:ok, 400, %{"error" => "invalid_cursor"}}, 400, :invalid_cursor},
          {{:ok, 400, %{"error" => "invalid_limit"}}, 502, :application_refused},
          {{:ok, 401, %{"error" => "no_actor"}}, 502, :application_refused},
          {{:ok, 403, %{"refused" => "missing_capability"}}, 502, :application_refused},
          {{:ok, 404, %{"error" => "not_found"}}, 502, :application_refused},
          {{:ok, 500, %{"errors" => %{"detail" => "Internal Server Error"}}}, 503,
           :application_unavailable},
          {{:ok, 502, %{}}, 503, :application_unavailable},
          {{:ok, 504, %{}}, 503, :application_unavailable},
          {{:ok, 503, %{}}, 503, :application_unavailable},
          {{:error, :unavailable}, 503, :application_unavailable},
          {{:error, :too_large}, 413, :page_too_large}
        ] do
      mock_read(%{first: true, since: nil})
      mock_export([{"limit", "500"}], answered)
      assert answer(get(c, @path)) == refusal(status, code), inspect(answered)
    end
  end

  test "withholds a page the view does not allow, and logs why with the read and the credential, not the value",
       c do
    mock_read(%{first: true, since: nil})
    bad = put_in(ViewsFixtures.row(1), ["values", "due_on"], "2027-13-99")
    mock_export([{"limit", "500"}], {:ok, 200, page([], %{"rows" => [bad]})})

    log = capture_log(fn -> assert answer(get(c, @path)) == refusal(502, :invalid_value) end)

    assert log =~
             "the ei role withheld a page of the view production/paper-mill/plan_lines: a value " <>
               "of the field due_on is not valid against its schema (read read-1, credential jti-1)"

    refute log =~ "2027-13-99"
  end

  test "withholds a page of a read by changes without removed, and a whole read's page with a removed key",
       c do
    mock_read(%{first: true, since: "2026-12-21T02:00:04Z"})

    mock_export(
      [{"limit", "500"}, {"since", "2026-12-21T02:00:04Z"}],
      {:ok, 200, page([1]) |> Map.delete("removed")}
    )

    capture_log(fn ->
      assert answer(get(c, @path <> "?since=2026-12-21T02:00:04Z")) ==
               refusal(502, :invalid_value)
    end)

    mock_read(%{first: true, since: nil})
    mock_export([{"limit", "500"}], {:ok, 200, page([1], %{"removed" => [[2]]})})

    capture_log(fn -> assert answer(get(c, @path)) == refusal(502, :invalid_value) end)
  end

  test "a page that passes the role's bound once pseudonymised is page_too_large", c do
    mock_read(%{first: true, since: nil})
    row = put_in(ViewsFixtures.row(1), ["values", "machines"], List.duplicate("m", 160_000))
    mock_export([{"limit", "500"}], {:ok, 200, page([], %{"rows" => [row]})})

    capture_log(fn -> assert answer(get(c, @path)) == refusal(413, :page_too_large) end)
  end

  test "a page that takes longer than the role's limits is page_too_large", c do
    opts =
      Endpoint.init(
        settings: @settings,
        rate: [requests: 600],
        in_flight: c.in_flight,
        limits: Keyword.merge(Bounded.limits(), reductions: 1)
      )

    mock_read(%{first: true, since: nil})
    mock_export([{"limit", "500"}], {:ok, 200, page(Enum.to_list(1..10_000))})

    capture_log(fn ->
      assert answer(get(%{c | opts: opts}, @path)) == refusal(413, :page_too_large)
    end)
  end

  test "an answer that takes more memory to read than the role's limit is page_too_large", c do
    mock_read(%{first: true, since: nil})
    # 2 MiB of nothing but nested lists, which take 60 times as much once they are read.
    nested = String.duplicate("[", 1_048_576) <> String.duplicate("]", 1_048_576)

    expect(ApplicationsMock, :export, fn @address, _pairs, "the-credential" ->
      {:ok, 200, nested}
    end)

    log =
      capture_log(fn -> assert answer(get(c, @path)) == refusal(413, :page_too_large) end)

    assert log =~
             "needed more memory than its limit for a page of the view " <>
               "production/paper-mill/plan_lines (read read-1, credential jti-1)"
  end

  # The export document decides what the view's entry takes, so it is built within the limit too.
  test "a view whose entry takes more memory than the role's limit is page_too_large", c do
    limits = Keyword.merge(Bounded.limits(), heap_words: div(16 * 1_048_576, 8))
    settings = [settings: @settings, rate: [requests: 600], in_flight: c.in_flight]
    c = %{c | opts: Endpoint.init(settings ++ [limits: limits])}
    words = %{"type" => "string", "enum" => Enum.map(1..100, &"word #{&1}")}
    [key | _others] = ViewsFixtures.entry()["fields"]
    fields = for n <- 1..2_000, do: %{key | "name" => "field_#{n}", "schema" => words}
    entry = %{ViewsFixtures.entry() | "fields" => [key | fields]}

    mock_read(%{first: true, since: nil}, %{entry: entry})
    mock_export([{"limit", "500"}], {:ok, 200, page([])})

    log = capture_log(fn -> assert answer(get(c, @path)) == refusal(413, :page_too_large) end)
    assert log =~ "needed more memory than its limit for a page of the view"
  end

  test "an answer that is not JSON is application_unavailable", c do
    mock_read(%{first: true, since: nil})

    expect(ApplicationsMock, :export, fn @address, _pairs, "the-credential" ->
      {:ok, 200, "not json"}
    end)

    assert answer(get(c, @path)) == refusal(503, :application_unavailable)
  end

  test "an entry the role cannot read with is unavailable", c do
    mock_read(%{first: true, since: nil}, %{entry: Map.delete(ViewsFixtures.entry(), "key")})
    mock_export([{"limit", "500"}], {:ok, 200, page([])})

    log = capture_log(fn -> assert answer(get(c, @path)) == refusal(503, :unavailable) end)
    assert log =~ "the view has no key or no fields (read read-1, credential jti-1)"
  end

  test "answers the governance plane's refusals", c do
    for {refused, status, body} <- [
          {:not_exported, 404,
           %{"error" => "not_exported", "message" => Endpoint.message(:view_not_exported)}},
          {:invalid_token, 401,
           %{"error" => "invalid_token", "message" => Endpoint.message(:invalid_token)}},
          {{:rate_limited, 3}, 429,
           %{"error" => "rate_limited", "message" => Endpoint.message(:governance_rate)}},
          {:pseudonym_key_changed, 503,
           %{"error" => "unavailable", "message" => Endpoint.message(:unavailable)}}
        ] do
      expect(GovernanceMock, :read, fn _settings, _token, _fingerprint, _asked ->
        {:error, refused}
      end)

      {conn, _log} = with_log(fn -> get(c, @path) end)
      assert {conn.status, body(conn)} == {status, body}, inspect(refused)
    end
  end

  test "holds the request open from the governance plane's answer to its last byte, as one of the recipient's",
       c do
    mock_read(%{first: true, since: nil})

    expect(ApplicationsMock, :export, fn @address, _pairs, "the-credential" ->
      assert [_open] = Registry.lookup(c.in_flight, @recipient.id)
      ViewsFixtures.sent({:ok, 200, page([1])})
    end)

    assert get(c, @path).status == 200
    assert Registry.lookup(c.in_flight, @recipient.id) == []
  end

  test "refuses a recipient's request past the requests it holds open, before the application is called",
       c do
    test = self()

    holders =
      for _open <- 1..InFlight.limit() do
        spawn_link(fn ->
          InFlight.hold(c.in_flight, @recipient.id, fn ->
            send(test, :held)
            receive do: (:done -> :ok)
          end)
        end)
      end

    for _holder <- holders, do: assert_receive(:held)
    mock_read(%{first: true, since: nil})

    conn = get(c, @path)

    assert {conn.status, body(conn)} ==
             {429, %{"error" => "rate_limited", "message" => Endpoint.message(:busy)}}

    for holder <- holders, do: send(holder, :done)
  end

  defp get(c, path) do
    conn = conn(:get, path)
    Endpoint.call(%{conn | req_headers: [{"authorization", "Bearer the-token"}]}, c.opts)
  end

  defp body(conn), do: Jason.decode!(conn.resp_body)

  # The status and the body, a sealed `next` shown as `:sealed`.
  defp answer(conn) do
    body = body(conn)
    {conn.status, if(is_binary(body["next"]), do: %{body | "next" => :sealed}, else: body)}
  end

  defp refusal(503, {:not_ready, state} = code),
    do: {503, %{"error" => "not_ready", "message" => Endpoint.message(code), "state" => state}}

  defp refusal(400, :invalid_view_limit),
    do: {400, %{"error" => "invalid_request", "message" => Endpoint.message(:invalid_view_limit)}}

  defp refusal(status, code),
    do: {status, %{"error" => Atom.to_string(code), "message" => Endpoint.message(code)}}

  defp json(value), do: value |> Jason.encode!() |> Jason.decode!()

  defp page(ids, members \\ %{}),
    do: ViewsFixtures.page(Enum.map(ids, &ViewsFixtures.row/1), members)

  defp sealed(members) do
    {:ok, sealed} =
      Cursor.seal(
        @cursor_key,
        Map.merge(
          %{
            recipient: @recipient.id,
            generation: 1,
            environment: "production",
            application: "paper-mill",
            view: "plan_lines",
            kind: "rows",
            format: ViewsFixtures.format(),
            read_at: @read_at,
            changes: false,
            cursor: "app-1"
          },
          members
        )
      )

    sealed
  end

  # A cursor sealed under the role's key a second more than 24 hours ago.
  defp expired do
    Plug.Crypto.encrypt(@cursor_key, "ehos-ei-cursor", %{recipient: @recipient.id, cursor: "c"},
      signed_at: System.system_time(:second) - 86_401
    )
  end

  defp mock_read(asked, grant \\ %{}) do
    fingerprint = Pseudonyms.fingerprint(ViewsFixtures.master())

    asked =
      Map.merge(
        %{kind: :rows, environment: "production", application: "paper-mill", view: "plan_lines"},
        asked
      )

    expect(GovernanceMock, :read, fn @settings, "the-token", ^fingerprint, ^asked ->
      {:ok,
       Map.merge(
         %{
           recipient: @recipient,
           read: "read-1",
           address: @address,
           credential: "the-credential",
           jti: "jti-1",
           entry: ViewsFixtures.entry(),
           dropped: ViewsFixtures.dropped(),
           format: ViewsFixtures.format(),
           generation: 1,
           titles: %{}
         },
         grant
       )}
    end)
  end

  defp mock_export(pairs, answered) do
    pairs = [{"view", "plan_lines"}, {"kind", "rows"} | pairs]

    expect(ApplicationsMock, :export, fn @address, ^pairs, "the-credential" ->
      ViewsFixtures.sent(answered)
    end)
  end
end
