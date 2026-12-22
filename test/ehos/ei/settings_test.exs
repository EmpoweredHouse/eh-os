defmodule Ehos.Ei.SettingsTest do
  use ExUnit.Case, async: true

  alias Ehos.Ei.Settings

  @given %{
    "governance" => "https://ehos-governance.ehos-system.svc:4444",
    "governanceCa" => "/etc/ehos/governance-ca/ca.crt",
    "tokenFile" => "/var/run/ehos/governance/token",
    "issuer" => "https://ehos.example.com",
    "pseudonymKeyFile" => "/etc/ehos/ei-pseudonym/key",
    "cursorKeyFile" => "/etc/ehos/ei-cursor/key"
  }

  test "reads the chart's settings, with the defaults of the optional ones" do
    assert Settings.from_env(%{"EHOS_EI" => JSON.encode!(@given)}) ==
             {:ok,
              %Settings{
                governance: "https://ehos-governance.ehos-system.svc:4444",
                governance_ca: "/etc/ehos/governance-ca/ca.crt",
                token_file: "/var/run/ehos/governance/token",
                issuer: "https://ehos.example.com",
                pseudonym_key_file: "/etc/ehos/ei-pseudonym/key",
                cursor_key_file: "/etc/ehos/ei-cursor/key",
                applications_ca: nil,
                port: 8080,
                health_port: 4001
              }}

    given =
      Map.merge(@given, %{
        "applicationsCa" => "/etc/ehos/applications-ca/ca.crt",
        "port" => 9090,
        "healthPort" => 9091
      })

    assert {:ok,
            %Settings{
              applications_ca: "/etc/ehos/applications-ca/ca.crt",
              port: 9090,
              health_port: 9091
            }} =
             Settings.from_env(%{"EHOS_EI" => JSON.encode!(given)})
  end

  test "names the role's own address from the issuer's host" do
    {:ok, settings} = Settings.from_env(%{"EHOS_EI" => JSON.encode!(@given)})
    assert Settings.address(settings) == "https://ei.ehos.example.com/"
  end

  test "refuses settings it cannot read, and says why" do
    assert Settings.from_env(%{}) == {:error, "EHOS_EI is not set"}
    assert Settings.from_env(%{"EHOS_EI" => "[]"}) == {:error, "EHOS_EI is not a JSON object"}
    assert Settings.from_env(%{"EHOS_EI" => "{"}) == {:error, "EHOS_EI is not a JSON object"}

    needs =
      {:error,
       "EHOS_EI needs governance (an https:// URL), governanceCa, tokenFile, issuer, " <>
         "pseudonymKeyFile and cursorKeyFile"}

    for key <- Map.keys(@given) do
      assert Settings.from_env(%{"EHOS_EI" => JSON.encode!(Map.delete(@given, key))}) == needs,
             key
    end

    plain = Map.put(@given, "governance", "http://ehos-governance:4444")
    assert Settings.from_env(%{"EHOS_EI" => JSON.encode!(plain)}) == needs

    invalid =
      {:error,
       "EHOS_EI: issuer is https://<host> alone, applicationsCa a file, and port and " <>
         "healthPort ports"}

    for {key, value} <- [
          {"issuer", "https://ehos.example.com/path"},
          {"issuer", "http://ehos.example.com"},
          {"applicationsCa", 1},
          {"port", 0},
          {"port", "8080"},
          {"healthPort", 70_000}
        ] do
      assert Settings.from_env(%{"EHOS_EI" => JSON.encode!(Map.put(@given, key, value))}) ==
               invalid,
             "#{key}: #{inspect(value)}"
    end
  end
end
