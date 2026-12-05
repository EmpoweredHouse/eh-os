defmodule Ehos.Mcp.SettingsTest do
  use ExUnit.Case, async: true

  alias Ehos.Mcp.Settings

  @given %{
    "governance" => "https://ehos-governance.ehos-system.svc:4444",
    "governanceCa" => "/etc/ehos/governance-ca/ca.crt",
    "tokenFile" => "/var/run/ehos/governance/token",
    "issuer" => "https://ehos.example.com",
    "requestStateKeyFile" => "/etc/ehos/mcp-state/key"
  }

  test "reads the chart's settings, with the defaults of the optional ones" do
    assert Settings.from_env(%{"EHOS_MCP" => JSON.encode!(@given)}) ==
             {:ok,
              %Settings{
                governance: "https://ehos-governance.ehos-system.svc:4444",
                governance_ca: "/etc/ehos/governance-ca/ca.crt",
                token_file: "/var/run/ehos/governance/token",
                issuer: "https://ehos.example.com",
                request_state_key_file: "/etc/ehos/mcp-state/key",
                applications_ca: nil,
                origins: [],
                port: 8080,
                health_port: 4001,
                max_credentials: 5_000,
                max_views: 1_000
              }}

    given =
      Map.merge(@given, %{
        "applicationsCa" => "/etc/ehos/applications-ca/ca.crt",
        "origins" => ["http://127.0.0.1:6274"],
        "maxCredentials" => 10,
        "maxViews" => 2
      })

    assert {:ok,
            %Settings{
              applications_ca: "/etc/ehos/applications-ca/ca.crt",
              origins: ["http://127.0.0.1:6274"],
              max_credentials: 10,
              max_views: 2
            } = settings} = Settings.from_env(%{"EHOS_MCP" => JSON.encode!(given)})

    assert Settings.host(settings) == "mcp.ehos.example.com"
  end

  test "says why it cannot read them" do
    assert Settings.from_env(%{}) == {:error, "EHOS_MCP is not set"}
    assert Settings.from_env(%{"EHOS_MCP" => "[]"}) == {:error, "EHOS_MCP is not a JSON object"}

    for missing <- Map.keys(@given) do
      assert {:error, "EHOS_MCP needs" <> _} =
               Settings.from_env(%{"EHOS_MCP" => JSON.encode!(Map.delete(@given, missing))}),
             missing
    end

    assert {:error, "EHOS_MCP needs" <> _} =
             Settings.from_env(%{
               "EHOS_MCP" => JSON.encode!(%{@given | "governance" => "http://governance"})
             })

    for {key, value} <- [
          {"issuer", "http://ehos.example.com"},
          {"issuer", "https://ehos.example.com/path"},
          {"applicationsCa", 1},
          {"origins", "http://127.0.0.1:6274"},
          {"origins", ["127.0.0.1"]},
          {"port", 0},
          {"healthPort", "4001"},
          {"maxCredentials", 50_001},
          {"maxViews", 0}
        ] do
      assert {:error, "EHOS_MCP: " <> _} =
               Settings.from_env(%{"EHOS_MCP" => JSON.encode!(Map.put(@given, key, value))}),
             "#{key}: #{inspect(value)}"
    end
  end
end
