defmodule Ehos.Ei.EndpointTest do
  # The role's listener as a recipient reaches it, with the governance plane, the role's keys and
  # the rate limit's counter mocked. The answers the governance plane gives here are the examples of
  # the role's API description, which `Ehos.Ei.OpenApiTest` holds to its schemas.
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Hammox
  import Plug.Conn
  import Plug.Test

  alias Ehos.Ei.{Endpoint, GovernanceMock, InFlight, KeysMock, OpenApi, Pseudonyms, Settings}

  setup :verify_on_exit!

  @key String.duplicate("k", 32)
  @recipient %{id: "0f8e6c1a-5b7d-4e2f-9a31-6c2d8e4b7f10", name: "EI", pseudonym_generation: 1}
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

    %{
      in_flight: in_flight,
      opts: Endpoint.init(settings: @settings, rate: [requests: 600], in_flight: in_flight)
    }
  end

  describe "the paths" do
    test "answers its API description to anyone, without a token" do
      conn = Endpoint.call(conn(:get, "/openapi.json"), Endpoint.init(opts()))

      assert conn.status == 200
      assert conn.resp_body == OpenApi.document()
      assert get_resp_header(conn, "content-type") == ["application/json; charset=utf-8"]
    end

    test "answers 404 not_found to a path or a method it does not have, before it reads a token",
         c do
      for {method, path} <- [
            {:get, "/"},
            {:get, "/v1"},
            {:get, "/v1/catalog/production"},
            {:get, "/v1/catalog/production/planning/more"},
            {:get, "/v1/catalog/Production/planning"},
            {:get, "/v1/catalog/production/Planning"},
            {:get, "/v1/catalog/-production/planning"},
            {:get, "/v1/catalog/#{String.duplicate("e", 55)}/planning"},
            {:get, "/v1/catalog/production/#{String.duplicate("a", 64)}"},
            {:get, "/v1/views/production/planning"},
            {:get, "/v1/views/production/planning/1lines"},
            {:get, "/v1/views/production/planning/plan-lines"},
            {:get, "/v1/views/production/planning/#{String.duplicate("v", 64)}"},
            {:get, "/v1/views/Production/planning/lines"},
            {:post, "/v1/views/production/planning/lines"},
            {:post, "/v1/catalog"},
            {:put, "/v1/catalog"},
            {:delete, "/openapi.json"}
          ] do
        conn = request(c, method, path)

        assert {conn.status, body(conn)} ==
                 {404, %{"error" => "not_found", "message" => Endpoint.message(:not_found)}},
               "#{method} #{path}"
      end
    end
  end

  describe "the token" do
    test "without one, answers 401 with a challenge that names no error", c do
      for headers <- [[], [{"authorization", "Basic dXNlcjpwYXNz"}]] do
        conn = request(c, :get, "/v1/catalog", headers)

        assert conn.status == 401
        assert get_resp_header(conn, "www-authenticate") == [~s(Bearer realm="ehos")]

        assert body(conn) == %{
                 "error" => "invalid_token",
                 "message" => Endpoint.message(:no_token)
               }
      end
    end

    test "refuses a bearer token that is empty, too long or sent twice, without asking EHOS", c do
      long = "Bearer " <> String.duplicate("t", 8_193)

      for headers <- [
            [{"authorization", "Bearer "}],
            [{"authorization", "Bearer"}],
            [{"authorization", long}],
            [{"authorization", "Bearer one"}, {"authorization", "Bearer two"}]
          ] do
        conn = request(c, :get, "/v1/catalog", headers)

        assert {conn.status, get_resp_header(conn, "www-authenticate")} ==
                 {401, [~s(Bearer realm="ehos", error="invalid_token")]}

        assert body(conn)["error"] == "invalid_token"
      end
    end

    test "answers 401 with the error in its challenge to a token EHOS refuses", c do
      mock_pseudonym_key()
      mock_catalog(:all, {:error, :invalid_token})

      conn = request(c, :get, "/v1/catalog")

      assert conn.status == 401

      assert get_resp_header(conn, "www-authenticate") == [
               ~s(Bearer realm="ehos", error="invalid_token")
             ]

      assert body(conn) == %{
               "error" => "invalid_token",
               "message" => Endpoint.message(:invalid_token)
             }
    end
  end

  describe "the catalog" do
    test "sends on what EHOS answers for the recipient the token names, asked with the fingerprint of the role's pseudonym key",
         c do
      catalog = example("Catalog")
      mock_pseudonym_key()
      mock_catalog(:all, {:ok, @recipient, catalog})
      mock_hit(:allow)

      conn = request(c, :get, "/v1/catalog")

      assert {conn.status, body(conn)} == {200, catalog}
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert get_resp_header(conn, "content-type") == ["application/json; charset=utf-8"]
      assert get_resp_header(conn, "set-cookie") == []
    end

    test "asks EHOS for one application's export in one environment", c do
      export = example("ApplicationExport")
      mock_pseudonym_key()
      mock_catalog({"production", "planning"}, {:ok, @recipient, export})
      mock_hit(:allow)

      conn = request(c, :get, "/v1/catalog/production/planning")

      assert {conn.status, body(conn)} == {200, export}
    end

    test "answers 404 not_exported to an environment or application EHOS does not export", c do
      mock_pseudonym_key()
      mock_catalog({"staging", "planning"}, {:error, :not_exported})

      conn = request(c, :get, "/v1/catalog/staging/planning")

      assert {conn.status, body(conn)} ==
               {404, %{"error" => "not_exported", "message" => Endpoint.message(:not_exported)}}
    end
  end

  describe "the domain feed" do
    @item "production/planning/3b1f2c4d-8e9a-4b7c-9d0e-1f2a3b4c5d6e"

    test "sends on a page of the feed EHOS answers, after the item and of the limit asked", c do
      page = example("FeedPage")
      mock_pseudonym_key()
      mock_feed(@item, 2, {:ok, @recipient, page})
      mock_hit(:allow)

      conn = request(c, :get, "/v1/domain/production/planning/feed?after=#{@item}&limit=2")

      assert {conn.status, body(conn)} == {200, page}
    end

    test "asks for 10 items from the first when the request names neither", c do
      mock_pseudonym_key()
      mock_feed(nil, 10, {:ok, @recipient, example("FeedPageEnd")})
      mock_hit(:allow)

      assert request(c, :get, "/v1/domain/production/planning/feed").status == 200
    end

    test "answers 400 to a limit or an after it does not take, before it reads a token", c do
      for {query, code} <- [
            {"limit=0", :invalid_limit},
            {"limit=51", :invalid_limit},
            {"limit=ten", :invalid_limit},
            {"limit=1.5", :invalid_limit},
            {"after=production/planning", :invalid_after},
            {"after=Production/planning/3b1f2c4d-8e9a-4b7c-9d0e-1f2a3b4c5d6e", :invalid_after},
            {"limit=%FF", :invalid_request}
          ] do
        conn = request(c, :get, "/v1/domain/production/planning/feed?" <> query, [])

        assert {conn.status, body(conn)} ==
                 {400, %{"error" => "invalid_request", "message" => Endpoint.message(code)}},
               query
      end
    end

    test "answers each refusal of the feed with its status and the role's own message", c do
      for {refusal, status, code, message} <- [
            {:not_exported, 404, "not_exported", :no_such_application},
            {:unknown_item, 409, "unknown_item", :unknown_item}
          ] do
        mock_pseudonym_key()
        mock_feed(nil, 10, {:error, refusal})
        conn = request(c, :get, "/v1/domain/production/planning/feed")

        assert {conn.status, body(conn)} ==
                 {status, %{"error" => code, "message" => Endpoint.message(message)}}
      end
    end

    test "sends on the whole description, and answers its refusals", c do
      current = example("CurrentDocument")
      mock_pseudonym_key()
      mock_current({:ok, @recipient, current})
      mock_hit(:allow)

      conn = request(c, :get, "/v1/domain/production/planning/current")
      assert {conn.status, body(conn)} == {200, current}

      for {refusal, status, code, message} <- [
            {:not_exported, 404, "not_exported", :no_such_application},
            {:no_document, 404, "no_document", :no_document},
            {:rendering, 503, "rendering", :rendering}
          ] do
        mock_pseudonym_key()
        mock_current({:error, refusal})
        conn = request(c, :get, "/v1/domain/production/planning/current")

        assert {conn.status, body(conn)} ==
                 {status, %{"error" => code, "message" => Endpoint.message(message)}}
      end
    end
  end

  describe "the bounds" do
    test "answers 429 with Retry-After when EHOS allows the recipient no more reads", c do
      mock_pseudonym_key()
      mock_catalog(:all, {:error, {:rate_limited, 7}})

      conn = request(c, :get, "/v1/catalog")

      assert {conn.status, get_resp_header(conn, "retry-after")} == {429, ["7"]}

      assert body(conn) == %{
               "error" => "rate_limited",
               "message" => Endpoint.message(:governance_rate)
             }
    end

    test "counts each request of the recipient EHOS named, and answers 429 past its rate, in whole seconds",
         c do
      mock_pseudonym_key()
      mock_catalog(:all, {:ok, @recipient, example("Catalog")})
      mock_hit({:deny, 1_500})

      conn = request(c, :get, "/v1/catalog")

      assert {conn.status, get_resp_header(conn, "retry-after")} == {429, ["2"]}

      assert body(conn) == %{
               "error" => "rate_limited",
               "message" =>
                 "This recipient sent more than 600 requests in 1 minute. " <>
                   "Wait for the seconds that Retry-After gives."
             }
    end

    test "answers 429 to a recipient that holds #{InFlight.limit()} requests open", c do
      test = self()

      holders =
        for _held <- 1..InFlight.limit() do
          holder =
            spawn_link(fn ->
              {:ok, _owner} = Registry.register(c.in_flight, @recipient.id, nil)
              send(test, :held)

              receive do
                :done -> :ok
              end
            end)

          assert_receive :held
          holder
        end

      mock_pseudonym_key()
      mock_catalog(:all, {:ok, @recipient, example("Catalog")})
      mock_hit(:allow)

      conn = request(c, :get, "/v1/catalog")

      assert {conn.status, get_resp_header(conn, "retry-after")} == {429, ["1"]}
      assert body(conn) == %{"error" => "rate_limited", "message" => Endpoint.message(:busy)}

      Enum.each(holders, &send(&1, :done))
    end

    test "does not send an answer larger than 4 MiB, and logs it", c do
      mock_pseudonym_key()

      mock_catalog(
        :all,
        {:ok, @recipient, %{"a" => String.duplicate("a", Ehos.Ei.max_answer_bytes())}}
      )

      mock_hit(:allow)

      log =
        capture_log(fn ->
          conn = request(c, :get, "/v1/catalog")
          assert {conn.status, body(conn)["error"]} == {503, "unavailable"}
        end)

      assert log =~ "the governance plane answered the ei role more than it may send on"
    end
  end

  describe "when EHOS cannot decide" do
    test "answers 503 unavailable, and logs a pseudonym key EHOS did not pin", c do
      mock_pseudonym_key()
      mock_catalog(:all, {:error, :pseudonym_key_changed})

      log =
        capture_log(fn ->
          conn = request(c, :get, "/v1/catalog")

          assert {conn.status, body(conn)} ==
                   {503, %{"error" => "unavailable", "message" => Endpoint.message(:unavailable)}}
        end)

      assert log =~ "the role's pseudonym key is not the one EHOS pinned"
    end

    test "answers 503 unavailable when EHOS does not answer, or refuses the role's call", c do
      for refusal <- [:unavailable, :invalid_request] do
        mock_pseudonym_key()
        mock_catalog(:all, {:error, refusal})

        capture_log(fn ->
          conn = request(c, :get, "/v1/catalog")
          assert {conn.status, body(conn)["error"]} == {503, "unavailable"}
        end)
      end
    end
  end

  defp opts, do: [settings: @settings, rate: [requests: 600], in_flight: :unused]

  defp request(c, method, path, headers \\ [{"authorization", "Bearer the-token"}]) do
    conn = conn(method, path)
    Endpoint.call(%{conn | req_headers: conn.req_headers ++ headers}, c.opts)
  end

  defp body(conn), do: Jason.decode!(conn.resp_body)

  defp example(name),
    do: Jason.decode!(OpenApi.document())["components"]["examples"][name]["value"]

  defp mock_pseudonym_key, do: expect(KeysMock, :pseudonym, fn -> @key end)

  defp mock_catalog(scope, answer) do
    fingerprint = Pseudonyms.fingerprint(@key)

    expect(GovernanceMock, :catalog, fn @settings, "the-token", ^fingerprint, ^scope ->
      answer
    end)
  end

  defp mock_feed(after_item, limit, answer) do
    fingerprint = Pseudonyms.fingerprint(@key)

    expect(GovernanceMock, :feed, fn @settings,
                                     "the-token",
                                     ^fingerprint,
                                     {"production", "planning"},
                                     ^after_item,
                                     ^limit ->
      answer
    end)
  end

  defp mock_current(answer) do
    fingerprint = Pseudonyms.fingerprint(@key)

    expect(GovernanceMock, :current, fn @settings,
                                        "the-token",
                                        ^fingerprint,
                                        {"production", "planning"} ->
      answer
    end)
  end

  defp mock_hit(:allow) do
    expect(Ehos.RateLimitMock, :hit, fn "ei requests " <> id, 60_000, 600, 1
                                        when id == @recipient.id ->
      {:allow, 1}
    end)
  end

  defp mock_hit({:deny, milliseconds}) do
    expect(Ehos.RateLimitMock, :hit, fn "ei requests " <> _id, 60_000, 600, 1 ->
      {:deny, milliseconds}
    end)
  end
end
