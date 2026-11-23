defmodule Ehos.Gateway.ChildrenTest do
  use ExUnit.Case, async: true

  alias Ehos.Gateway.Settings

  @settings %Settings{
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
  }

  test "starts its registries, its counter, its certificate, its check, its probes and its listener" do
    assert length(Ehos.Gateway.children(settings: @settings)) == 7
  end

  test "does not start on settings it could not read, and says why" do
    assert_raise RuntimeError, "cannot start the data gateway: EHOS_GATEWAY is not set", fn ->
      Ehos.Gateway.children(settings_error: "EHOS_GATEWAY is not set")
    end
  end

  test "its listener asks each client for a certificate, over TLS 1.3 alone, after the PROXY header" do
    options = Ehos.Gateway.listener_options(@settings)
    island = options[:thousand_island_options]

    assert island[:transport_module] == EhosWeb.TLSTransport
    assert island[:num_acceptors] == 1
    assert island[:num_connections] == 550
    assert options[:http_1_options] == [max_requests: 1]
    assert island[:transport_options][:versions] == [:"tlsv1.3"]
    assert island[:transport_options][:verify] == :verify_peer
    assert island[:transport_options][:fail_if_no_peer_cert] == true
    refute Keyword.has_key?(island[:transport_options], :client_renegotiation)
  end
end
