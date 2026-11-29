defmodule Ehos.Gateway.SettingsTest do
  use ExUnit.Case, async: true

  alias Ehos.Gateway.Settings

  @given %{
    "governance" => "https://ehos-governance.ehos-system.svc:4444",
    "governanceCa" => "/etc/ehos/gateway-ca/ca.crt",
    "tokenFile" => "/var/run/ehos/governance/token",
    "certificate" => "/etc/ehos/gateway-tls",
    "relay" => "ehos-relay.ehos-data.svc"
  }

  test "reads the chart's settings and the pod's name, with the bounds' defaults" do
    assert Settings.from_env(%{"EHOS_GATEWAY" => JSON.encode!(@given), "POD_NAME" => "gw-0"}) ==
             {:ok,
              %Settings{
                governance: "https://ehos-governance.ehos-system.svc:4444",
                governance_ca: "/etc/ehos/gateway-ca/ca.crt",
                token_file: "/var/run/ehos/governance/token",
                certificate: "/etc/ehos/gateway-tls",
                relay: "ehos-relay.ehos-data.svc",
                replica: "gw-0",
                relay_port: 5433,
                port: 8443,
                health_port: 4001,
                max_tunnels: 500,
                connections_per_client: 20
              }}

    given = Map.merge(@given, %{"maxTunnels" => 10, "connectionsPerClient" => 2})

    assert {:ok, %Settings{max_tunnels: 10, connections_per_client: 2}} =
             Settings.from_env(%{"EHOS_GATEWAY" => JSON.encode!(given), "POD_NAME" => "gw-0"})
  end

  test "says why it cannot read them" do
    env = %{"POD_NAME" => "gw-0"}

    assert Settings.from_env(env) == {:error, "EHOS_GATEWAY is not set"}

    assert Settings.from_env(Map.put(env, "EHOS_GATEWAY", "[]")) ==
             {:error, "EHOS_GATEWAY is not a JSON object"}

    assert Settings.from_env(%{"EHOS_GATEWAY" => JSON.encode!(@given)}) ==
             {:error, "POD_NAME is not set"}

    assert {:error, "EHOS_GATEWAY needs" <> _} =
             Settings.from_env(
               Map.put(env, "EHOS_GATEWAY", JSON.encode!(%{@given | "governance" => "http://x"}))
             )

    assert {:error, "EHOS_GATEWAY needs" <> _} =
             Settings.from_env(
               Map.put(env, "EHOS_GATEWAY", JSON.encode!(Map.delete(@given, "relay")))
             )

    for {key, value} <- [
          {"port", "8443"},
          {"relayPort", 0},
          {"maxTunnels", 2_001},
          {"connectionsPerClient", 0}
        ] do
      assert {:error, "EHOS_GATEWAY: port" <> _} =
               Settings.from_env(
                 Map.put(env, "EHOS_GATEWAY", JSON.encode!(Map.put(@given, key, value)))
               )
    end
  end
end
