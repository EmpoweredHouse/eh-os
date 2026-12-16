defmodule Ehos.Licensing.ClientTest do
  # D-212 (#2607): the calls to the license server read each answer as the protocol's examples give
  # it, and fail within their bound when the server refuses the connection or never answers.
  use ExUnit.Case, async: true

  alias Ehos.Licensing.ClientImpl
  alias Ehos.LicensingFakeServer, as: FakeServer

  @moduletag evidence: "D-212"

  @server "https://get-license.empowered.house"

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
                revoked_keys: []
              }}

    refused = FakeServer.example("12-report-refused-audience")

    assert ClientImpl.report(@server, refused["request"]["body"], plug: plug(refused)) ==
             {:error, {:refused, "invalid_audience"}}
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

  test "a call's answer comes at the time it was made and the whole seconds it took" do
    assert Ehos.Licensing.Client.timed(1_000, fn -> Process.sleep(1_100) && :answer end) ==
             {:answer, 1_001}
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
