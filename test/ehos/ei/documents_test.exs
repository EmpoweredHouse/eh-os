defmodule Ehos.Ei.DocumentsTest do
  # A read of a document view's documents through the role's listener, with the governance plane,
  # the application, the role's keys and the rate limit's counter mocked, on a synthetic document
  # view (`Ehos.Ei.DocumentsFixtures`). `Ehos.Ei.OpenApiTest` holds these answers to the role's API
  # description.
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Hammox
  import Plug.Test

  alias Ehos.Ei.{
    ApplicationsMock,
    Cursor,
    DocumentsFixtures,
    Endpoint,
    GovernanceMock,
    InFlight,
    KeysMock,
    Pseudonyms,
    Settings,
    ViewsFixtures
  }

  @moduletag evidence: "D-EI"

  setup :verify_on_exit!

  @cursor_key String.duplicate("c", 32)
  @recipient %{id: ViewsFixtures.recipient(), name: "EI", pseudonym_generation: 1}
  @address "https://paper-mill.production.ehos.test"
  @path "/v1/documents/production/paper-mill/products"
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

    %{opts: Endpoint.init(settings: @settings, rate: [requests: 600], in_flight: in_flight)}
  end

  test "reads a document view whole, page by page, each document as a person reads it", c do
    mock_read(%{first: true})

    mock_export(
      [{"limit", "500"}],
      {:ok, 200, page(["p-1"], %{"next" => "app-1"})}
    )

    first = get(c, @path)

    assert answer(first) ==
             {200,
              %{
                "format" => DocumentsFixtures.format(),
                "documents" => [json(DocumentsFixtures.answered("p-1"))],
                "next" => :sealed
              }}

    mock_read(%{first: false})
    mock_export([{"limit", "10"}, {"cursor", "app-1"}], {:ok, 200, page(["p-2"])})

    last = get(c, @path <> "?" <> URI.encode_query(cursor: body(first)["next"], limit: 10))

    assert answer(last) ==
             {200,
              %{
                "format" => DocumentsFixtures.format(),
                "documents" => [json(DocumentsFixtures.answered("p-2"))],
                "next" => nil
              }}
  end

  test "refuses a since before it asks EHOS: a document view is always read whole", c do
    for query <- [[since: "2026-12-21T02:00:04Z"], [since: "yesterday"]] do
      conn = get(c, @path <> "?" <> URI.encode_query(query))

      assert {conn.status, body(conn)} ==
               {400,
                %{"error" => "invalid_since", "message" => Endpoint.message(:documents_whole)}}
    end
  end

  test "refuses a cursor of a read of rows, and a read of rows refuses one of documents", c do
    rows = sealed(%{kind: "rows"})
    mock_read(%{first: false})

    assert answer(get(c, @path <> "?" <> URI.encode_query(cursor: rows))) ==
             refusal(400, :invalid_cursor)

    expect(GovernanceMock, :read, fn _settings, _token, _fingerprint, %{kind: :rows} ->
      {:ok, grant(%{entry: ViewsFixtures.entry(), format: ViewsFixtures.format()})}
    end)

    documents = sealed(%{view: "plan_lines", format: ViewsFixtures.format()})
    views = "/v1/views/production/paper-mill/plan_lines?" <> URI.encode_query(cursor: documents)
    assert answer(get(c, views)) == refusal(400, :invalid_cursor)
  end

  test "answers not_a_document for a view the catalog does not mark a document view", c do
    expect(GovernanceMock, :read, fn _settings, _token, _fingerprint, %{kind: :documents} ->
      {:error, :not_a_document}
    end)

    assert answer(get(c, @path)) == refusal(404, :not_a_document)
  end

  test "withholds a page with an attribute of a field the view does not export, and logs why, not the value",
       c do
    mock_read(%{first: true})
    cost = %{"field" => "cost", "label" => "Cost", "type" => "string", "value" => "secret-7"}
    document = Map.update!(DocumentsFixtures.document("p-1"), "attributes", &[cost | &1])
    mock_export([{"limit", "500"}], {:ok, 200, DocumentsFixtures.page([document])})

    log = capture_log(fn -> assert answer(get(c, @path)) == refusal(502, :invalid_value) end)

    assert log =~
             "the ei role withheld a page of the view production/paper-mill/products: a document " <>
               "has an attribute of 1 field that the view does not export: cost (read read-1, " <>
               "credential jti-1)"

    refute log =~ "secret-7"
  end

  test "logs no name of an attribute that a field cannot have", c do
    mock_read(%{first: true})
    unknown = %{"field" => "jan@example.com", "label" => nil, "type" => "string", "value" => "x"}
    document = Map.update!(DocumentsFixtures.document("p-1"), "attributes", &[unknown | &1])
    mock_export([{"limit", "500"}], {:ok, 200, DocumentsFixtures.page([document])})

    log = capture_log(fn -> assert answer(get(c, @path)) == refusal(502, :invalid_value) end)

    assert log =~ "has an attribute of 1 field that the view does not export (read read-1"
    refute log =~ "jan@example.com"
  end

  test "ends the work on a page past the role's limits, as it does on rows", c do
    page = page(Enum.map(1..2_000, &"p-#{&1}"))

    for {limits, why} <- [
          {[milliseconds: 5_000, reductions: 1, heap_words: 10_000_000],
           "the ei role took longer than its limits on a page"},
          {[milliseconds: 5_000, reductions: 200_000_000, heap_words: 100_000],
           "the ei role needed more memory than its limit for a page"}
        ] do
      mock_read(%{first: true})
      mock_export([{"limit", "500"}], {:ok, 200, page})
      opts = %{c.opts | limits: limits}

      log =
        capture_log(fn ->
          assert answer(get(%{c | opts: opts}, @path)) == refusal(413, :page_too_large)
        end)

      assert log =~ why
    end
  end

  test "a page whose units alone are more than the role answers is page_too_large, and logs that",
       c do
    [first | fields] = DocumentsFixtures.entry()["fields"]
    unit = String.duplicate("u", Ehos.Ei.max_answer_bytes())
    counted = put_in(first, ["schema", "x-ehos-contract-unit"], unit)

    mock_read(%{first: true}, %{
      entry: %{DocumentsFixtures.entry() | "fields" => [counted | fields]}
    })

    mock_export([{"limit", "500"}], {:ok, 200, page(["p-1"])})

    log = capture_log(fn -> assert answer(get(c, @path)) == refusal(413, :page_too_large) end)

    assert log =~
             "a page of the view production/paper-mill/products is larger than the ei role sends"

    refute log =~ "took longer"
  end

  test "an entry that is not a document view is unavailable", c do
    mock_read(%{first: true}, %{entry: %{DocumentsFixtures.entry() | "document" => false}})
    mock_export([{"limit", "500"}], {:ok, 200, DocumentsFixtures.page([])})

    log = capture_log(fn -> assert answer(get(c, @path)) == refusal(503, :unavailable) end)
    assert log =~ "the view is not a document view (read read-1, credential jti-1)"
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

  defp refusal(status, code),
    do: {status, %{"error" => Atom.to_string(code), "message" => Endpoint.message(code)}}

  defp json(value), do: value |> Jason.encode!() |> Jason.decode!()

  defp page(ids, members \\ %{}),
    do: DocumentsFixtures.page(Enum.map(ids, &DocumentsFixtures.document/1), members)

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
            view: "products",
            kind: "documents",
            format: DocumentsFixtures.format(),
            read_at: nil,
            changes: false,
            cursor: "app-1"
          },
          members
        )
      )

    sealed
  end

  defp grant(members) do
    Map.merge(
      %{
        recipient: @recipient,
        read: "read-1",
        address: @address,
        credential: "the-credential",
        jti: "jti-1",
        entry: DocumentsFixtures.entry(),
        dropped: DocumentsFixtures.dropped(),
        format: DocumentsFixtures.format(),
        generation: 1,
        titles: DocumentsFixtures.titles()
      },
      members
    )
  end

  defp mock_read(asked, members \\ %{}) do
    fingerprint = Pseudonyms.fingerprint(ViewsFixtures.master())

    asked =
      Map.merge(
        %{
          kind: :documents,
          environment: "production",
          application: "paper-mill",
          view: "products",
          since: nil
        },
        asked
      )

    expect(GovernanceMock, :read, fn @settings, "the-token", ^fingerprint, ^asked ->
      {:ok, grant(members)}
    end)
  end

  defp mock_export(pairs, answered) do
    pairs = [{"view", "products"}, {"kind", "documents"} | pairs]

    expect(ApplicationsMock, :export, fn @address, ^pairs, "the-credential" ->
      ViewsFixtures.sent(answered)
    end)
  end
end
