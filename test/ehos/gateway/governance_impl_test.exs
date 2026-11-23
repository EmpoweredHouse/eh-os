defmodule Ehos.Gateway.GovernanceImplTest do
  # The gateway's two calls over HTTPS, to an internal listener of the test's own, certified by a CA
  # the gateway is given, with the token read from its file at each call.
  use ExUnit.Case, async: true

  alias Ehos.Gateway.{GovernanceImpl, Settings}

  @moduletag :tmp_dir

  defmodule Listener do
    @moduledoc false
    use Plug.Router

    plug :match
    plug Plug.Parsers, parsers: [:json], json_decoder: JSON
    plug :dispatch

    post "/internal/v1/tunnels" do
      {status, body} = answer(conn)
      conn |> put_resp_content_type("application/json") |> send_resp(status, body)
    end

    post "/internal/v1/checks" do
      # The gateway says when it took the report, by its own clock.
      {:ok, _at, 0} = DateTime.from_iso8601(conn.body_params["asOf"])
      {status, body} = answer(conn)
      conn |> put_resp_content_type("application/json") |> send_resp(status, body)
    end

    # The test names the answer in the session's identifier or the replica's name.
    defp answer(%{body_params: params} = conn) do
      [token] = get_req_header(conn, "authorization")
      true = token == "Bearer the-token"
      Map.fetch!(answers(), params["session"] || params["replica"])
    end

    defp answers do
      %{
        "ok" =>
          {200,
           ~s({"target":{"host":"shared-rw.ehos-data.svc","port":5432},"expiresAt":"2026-11-16T13:00:00Z"})},
        "refused" => {403, ~s({"refused":"refused"})},
        "too_many" => {429, ~s({"refused":"too_many"})},
        "ended" => {409, ~s({"refused":"ended","endReason":"revoked"})},
        "broken" => {500, "oops"},
        "check" =>
          {200, ~s({"close":[{"session":"s-1","endReason":"expired"}],"acknowledged":["t-1"]})}
      }
    end
  end

  setup %{tmp_dir: dir} do
    san = {:Extension, {2, 5, 29, 17}, false, [{:dNSName, ~c"localhost"}]}

    data =
      :public_key.pkix_test_data(%{
        server_chain: %{
          root: [key: {:namedCurve, :secp256r1}, digest: :sha256],
          peer: [digest: :sha256, key: {:namedCurve, :secp256r1}, extensions: [san]]
        },
        client_chain: %{
          root: [key: {:namedCurve, :secp256r1}, digest: :sha256],
          peer: [digest: :sha256, key: {:namedCurve, :secp256r1}]
        }
      })

    server = data[:server_config]

    bandit =
      start_supervised!(
        {Bandit,
         plug: Listener,
         scheme: :https,
         ip: :loopback,
         port: 0,
         thousand_island_options: [
           transport_options: [cert: server[:cert], key: server[:key]]
         ]}
      )

    {:ok, {_address, port}} = ThousandIsland.listener_info(bandit)
    ca = Path.join(dir, "ca.crt")

    File.write!(
      ca,
      :public_key.pem_encode(
        for der <- data[:client_config][:cacerts], do: {:Certificate, der, :not_encrypted}
      )
    )

    token = Path.join(dir, "token")
    File.write!(token, "the-token\n")

    %{
      settings: %Settings{
        governance: "https://localhost:#{port}",
        governance_ca: ca,
        token_file: token,
        certificate: "unused",
        relay: "r",
        relay_port: 5433,
        replica: "check",
        port: 8443,
        health_port: 4001,
        max_tunnels: 500,
        connections_per_client: 20
      }
    }
  end

  test "resolves a tunnel to its target and its end", c do
    assert GovernanceImpl.resolve(c.settings, "ok", <<1, 2, 3>>, "t-1") ==
             {:ok,
              %{host: "shared-rw.ehos-data.svc", port: 5432, expires_at: ~U[2026-11-16 13:00:00Z]}}
  end

  test "reads each refusal, and anything else as no answer", c do
    assert GovernanceImpl.resolve(c.settings, "refused", <<1>>, "t") == {:error, :refused}
    assert GovernanceImpl.resolve(c.settings, "too_many", <<1>>, "t") == {:error, :too_many}

    assert GovernanceImpl.resolve(c.settings, "ended", <<1>>, "t") ==
             {:error, {:ended, "revoked"}}

    assert GovernanceImpl.resolve(c.settings, "broken", <<1>>, "t") == {:error, :unavailable}

    gone = %{c.settings | governance: "https://localhost:1"}
    assert GovernanceImpl.resolve(gone, "ok", <<1>>, "t") == {:error, :unavailable}
  end

  test "reports a check, and reads the sessions to close and the closes acknowledged", c do
    assert GovernanceImpl.check(
             c.settings,
             [],
             [%{tunnel: "t-1", session: "s-1"}],
             DateTime.utc_now()
           ) ==
             {:ok, %{close: [{"s-1", "expired"}], acknowledged: ["t-1"]}}

    assert GovernanceImpl.check(%{c.settings | replica: "broken"}, [], [], DateTime.utc_now()) ==
             {:error, :unavailable}
  end

  test "is unavailable without its token's file", c do
    assert GovernanceImpl.check(
             %{c.settings | token_file: "/nonexistent"},
             [],
             [],
             DateTime.utc_now()
           ) ==
             {:error, :unavailable}
  end
end
