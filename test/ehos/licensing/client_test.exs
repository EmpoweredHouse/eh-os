defmodule Ehos.Licensing.ClientTest do
  # D-212 (#2607), D-251: the calls to the license server read each answer as the protocol's
  # examples give it, and fail within their bound when the server refuses the connection or never
  # answers.
  use ExUnit.Case, async: true

  alias Ehos.Licensing.ClientImpl
  alias Ehos.LicensingFakeServer, as: FakeServer

  @moduletag evidence: "D-212"

  @server "https://get-license.empowered.house"

  # The request of examples 18 to 23, as it waits for a decision.
  @waiting %{
    id: "c7f3e9a1-4b2d-4e8f-a6c5-9d1e0f2b3a01",
    state: :waiting,
    asked_at: 1_797_933_600,
    decide_by: 1_798_106_400,
    license_by: nil,
    license: nil,
    reason: nil
  }

  test "a request for a code answers the code, the address, its end and the interval" do
    example = FakeServer.example("01-device-authorization")

    assert ClientImpl.device_authorization(@server, example["request"]["form"],
             plug: plug(example)
           ) ==
             {:ok,
              %{
                device_code: "GmRhmhcxhwAzkoEqiMEg_DnyEysNkuNhszIySk9eS",
                user_code: "KQTR-WMZB",
                verification_uri: "https://get-license.empowered.house/register",
                verification_uri_complete:
                  "https://get-license.empowered.house/register?code=KQTR-WMZB",
                expires_in: 900,
                interval: 5
              }}
  end

  test "a poll answers the license, or the server's refusal with its code" do
    success = FakeServer.example("06-token-success")

    assert ClientImpl.token(@server, success["request"]["form"], plug: plug(success)) ==
             {:ok, success["response"]["body"]["access_token"]}

    for {name, code} <- [
          {"02-token-pending", "authorization_pending"},
          {"03-token-slow-down", "slow_down"},
          {"04-token-denied", "access_denied"},
          {"05-token-expired", "expired_token"}
        ] do
      example = FakeServer.example(name)

      assert ClientImpl.token(@server, example["request"]["form"], plug: plug(example)) ==
               {:error, {:refused, code}}
    end
  end

  test "a report answers the licenses and the revocations, or the server's refusal" do
    example = FakeServer.example("10-report-revoked-license")
    body = example["response"]["body"]

    assert ClientImpl.report(@server, example["request"]["body"], plug: plug(example)) ==
             {:ok,
              %{
                licenses: body["licenses"],
                revoked_licenses:
                  Enum.map(body["revoked_licenses"], &%{jti: &1["jti"], exp: &1["exp"]}),
                revoked_keys: [],
                enterprise_request: nil
              }}

    refused = FakeServer.example("12-report-refused-audience")

    assert ClientImpl.report(@server, refused["request"]["body"], plug: plug(refused)) ==
             {:error, {:refused, "invalid_audience"}}
  end

  # D-251: the state of the installation's Enterprise request, in each answer to a report.
  test "a report's answer carries each state of the Enterprise request the examples give" do
    expected = [
      {"20-report-enterprise-waiting", %{@waiting | state: :waiting}},
      {"21-report-enterprise-accepted", %{@waiting | state: :accepted}},
      {"22-report-enterprise-licensed",
       %{
         @waiting
         | state: :licensed,
           license_by: 1_798_970_400,
           license: "d4b8f2c6-3e1a-4c7d-b9e5-0a2f1c3d4e33"
       }},
      {"23-report-enterprise-closed",
       %{
         @waiting
         | state: :closed,
           reason:
             "We could not confirm the legal name. Write to us, or ask again with the name " <>
               "in the register of companies."
       }}
    ]

    for {name, state} <- expected do
      example = FakeServer.example(name)

      assert {:ok, %{enterprise_request: ^state}} =
               ClientImpl.report(@server, example["request"]["body"], plug: plug(example)),
             name
    end
  end

  test "a report's answer with no Enterprise request reads as null" do
    example = FakeServer.example("07-report-nothing-new")
    body = Map.delete(example["response"]["body"], "enterprise_request")
    answer = %{example | "response" => %{example["response"] | "body" => body}}

    assert {:ok, %{enterprise_request: nil, licenses: [_ce]}} =
             ClientImpl.report(@server, "report", plug: plug(answer))
  end

  test "a report's answer whose Enterprise request is out of bounds keeps the rest of the answer" do
    example = FakeServer.example("22-report-enterprise-licensed")
    state = example["response"]["body"]["enterprise_request"]

    for changed <- [
          %{"state" => "paid"},
          %{"id" => ""},
          %{"id" => String.duplicate("a", 129)},
          %{"id" => "with space"},
          %{"asked_at" => -1},
          %{"asked_at" => 253_402_300_800},
          %{"decide_by" => "1798106400"},
          %{"license" => nil},
          %{"license_by" => nil},
          %{"reason" => "A reason only a closed request has."},
          %{"state" => "closed", "reason" => String.duplicate("a", 1001)},
          %{"state" => "closed", "reason" => ""},
          %{"state" => "closed", "reason" => "a\u0000b"},
          %{"state" => "waiting"},
          "licensed",
          []
        ] do
      object = if is_map(changed), do: Map.merge(state, changed), else: changed
      body = Map.put(example["response"]["body"], "enterprise_request", object)
      answer = %{example | "response" => %{example["response"] | "body" => body}}

      assert {:ok, %{enterprise_request: :out_of_bounds, licenses: licenses}} =
               ClientImpl.report(@server, "report", plug: plug(answer)),
             "accepted #{inspect(changed)}"

      assert licenses == example["response"]["body"]["licenses"]
    end
  end

  test "an Enterprise request answers the state of the new request" do
    example = FakeServer.example("18-enterprise-request")

    assert ClientImpl.enterprise_request(@server, example["request"]["body"], plug: plug(example)) ==
             {:ok, %{@waiting | state: :waiting}}
  end

  test "an Enterprise request while one is open is refused with the open one's state" do
    example = FakeServer.example("19-enterprise-request-refused-open")

    assert ClientImpl.enterprise_request(@server, example["request"]["body"], plug: plug(example)) ==
             {:error, {:request_open, %{@waiting | state: :waiting}}}

    answer = put_in(example["response"]["body"]["enterprise_request"]["state"], "unknown")

    assert ClientImpl.enterprise_request(@server, "request", plug: plug(answer)) ==
             {:error, {:request_open, nil}}
  end

  test "an Enterprise request refused for the licenses the installation holds says the code" do
    for {name, code} <- [
          {"24-enterprise-request-refused-held", "enterprise_held"},
          {"25-enterprise-request-refused-no-community-license", "no_community_license"}
        ] do
      example = FakeServer.example(name)

      assert ClientImpl.enterprise_request(@server, example["request"]["body"],
               plug: plug(example)
             ) == {:error, {:refused, code}}
    end
  end

  test "an Enterprise request refused for another reason says the server's code" do
    for code <- ~w(invalid_request invalid_signature unknown_installation replayed_request) do
      refused = fn conn ->
        Plug.Conn.send_resp(conn, 400, Jason.encode!(%{error: code, error_description: "No."}))
      end

      assert ClientImpl.enterprise_request(@server, "request", plug: refused) ==
               {:error, {:refused, code}}
    end
  end

  test "a refusal whose code is out of bounds is malformed, on every call" do
    # EHOS's own words for how a call ended are not the server's to send.
    reserved = ~w(ok timeout too_large unreachable malformed status_500)

    for code <-
          ["", "x\u0000", "Invalid", "invalid request", String.duplicate("e", 65), 7] ++ reserved do
      refused = fn conn -> Plug.Conn.send_resp(conn, 400, Jason.encode!(%{error: code})) end

      assert ClientImpl.enterprise_request(@server, "request", plug: refused) ==
               {:error, :malformed}

      assert ClientImpl.report(@server, "report", plug: refused) == {:error, :malformed}
    end
  end

  test "an Enterprise request answered with no state, or one out of bounds, brings nothing" do
    for body <- [%{}, %{"enterprise_request" => nil}, %{"enterprise_request" => %{"id" => "x"}}] do
      json = fn conn -> Plug.Conn.send_resp(conn, 200, Jason.encode!(body)) end

      assert ClientImpl.enterprise_request(@server, "request", plug: json) ==
               {:error, :malformed}
    end
  end

  test "an answer the protocol does not name, or that is not its shape, brings nothing" do
    assert ClientImpl.report(@server, "report", plug: &Plug.Conn.send_resp(&1, 503, "")) ==
             {:error, {:status, 503}}

    assert ClientImpl.report(@server, "report", plug: &Plug.Conn.send_resp(&1, 200, "{}")) ==
             {:error, :malformed}

    # A redirect is not followed, also with a place to go.
    redirect = fn conn ->
      conn
      |> Plug.Conn.put_resp_header("location", "https://elsewhere.example/oauth/token")
      |> Plug.Conn.send_resp(302, "")
    end

    assert ClientImpl.token(@server, %{}, plug: redirect) == {:error, {:status, 302}}
  end

  test "a code past its bounds, or an address to open that is not https, brings nothing" do
    example = FakeServer.example("01-device-authorization")
    body = example["response"]["body"]

    for changed <- [
          %{"expires_in" => 3_601},
          %{"expires_in" => 1_000_000_000_000},
          %{"interval" => 0},
          %{"interval" => 61},
          %{"user_code" => String.duplicate("A", 33)},
          %{"verification_uri" => "javascript:alert(1)"},
          %{"verification_uri" => "http://get-license.empowered.house/register"},
          %{"verification_uri_complete" => "data:text/html,hello"},
          %{
            "verification_uri" => "https://get-license.empowered.house@elsewhere.example/register"
          },
          %{"user_code" => "KQTR\u0000WMZB"},
          %{"interval" => "5"}
        ] do
      answer = %{
        example
        | "response" => %{example["response"] | "body" => Map.merge(body, changed)}
      }

      assert ClientImpl.device_authorization(@server, %{}, plug: plug(answer)) ==
               {:error, :malformed},
             "accepted #{inspect(Map.keys(changed))}"
    end
  end

  test "an interval the server sends as null is the protocol's 5 seconds" do
    example = FakeServer.example("01-device-authorization")
    body = Map.put(example["response"]["body"], "interval", nil)
    answer = %{example | "response" => %{example["response"] | "body" => body}}

    assert {:ok, %{interval: 5}} =
             ClientImpl.device_authorization(@server, %{}, plug: plug(answer))
  end

  test "a report's answer past its bounds brings nothing" do
    revoked = for n <- 1..257, do: %{"jti" => "jti-#{n}"}

    for body <- [
          %{
            "licenses" => List.duplicate("token", 33),
            "revoked_licenses" => [],
            "revoked_keys" => []
          },
          %{"licenses" => [], "revoked_licenses" => revoked, "revoked_keys" => []},
          %{"licenses" => [], "revoked_licenses" => [], "revoked_keys" => List.duplicate("t", 9)},
          %{
            "licenses" => [],
            "revoked_licenses" => [%{"jti" => String.duplicate("j", 129)}],
            "revoked_keys" => []
          },
          %{
            "licenses" => [],
            "revoked_licenses" => [%{"jti" => "jti", "exp" => 9_223_372_036_854_775_808}],
            "revoked_keys" => []
          }
        ] do
      json = fn conn -> Plug.Conn.send_resp(conn, 200, Jason.encode!(body)) end
      assert ClientImpl.report(@server, "report", plug: json) == {:error, :malformed}
    end
  end

  test "an answer over 1 MiB is not read" do
    large = String.duplicate("a", 1_048_577)

    assert ClientImpl.report(@server, "report", plug: &Plug.Conn.send_resp(&1, 200, large)) ==
             {:error, :too_large}
  end

  test "a refused connection fails at once" do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(socket)
    :ok = :gen_tcp.close(socket)

    assert ClientImpl.report("https://127.0.0.1:#{port}", "report", proxy: nil) ==
             {:error, :unreachable}
  end

  @tag timeout: 30_000
  test "a server that accepts the connection and never answers fails within 10 seconds" do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(socket)
    # Accepts, then holds the connection open and says nothing.
    _acceptor = spawn_link(fn -> hold(socket) end)

    {elapsed_us, result} =
      :timer.tc(fn -> ClientImpl.report("https://127.0.0.1:#{port}", "report", proxy: nil) end)

    assert result == {:error, :timeout}
    assert elapsed_us < 11_000_000
  end

  defp hold(socket) do
    {:ok, _connection} = :gen_tcp.accept(socket)
    Process.sleep(:infinity)
  end

  defp plug(example) do
    response = example["response"]

    fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(response["status"], Jason.encode!(response["body"]))
    end
  end
end
