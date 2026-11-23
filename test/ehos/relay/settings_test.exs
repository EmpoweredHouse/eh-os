defmodule Ehos.Relay.SettingsTest do
  use ExUnit.Case, async: true

  alias Ehos.Relay.Settings

  doctest Settings

  @moduletag evidence: "D-194"

  @given %{"instances" => ["shared-rw.ehos-data.svc", "trial-rw.ehos-data.svc"]}

  test "reads the chart's instances, with the defaults of the rest" do
    assert Settings.from_env(%{"EHOS_RELAY" => JSON.encode!(@given)}) ==
             {:ok,
              %Settings{
                instances: ["shared-rw.ehos-data.svc", "trial-rw.ehos-data.svc"],
                port: 5433,
                health_port: 4001,
                instance_port: 5432,
                max_connections: 1_000
              }}

    given =
      Map.merge(@given, %{"port" => 6000, "instancePort" => 6432, "maxConnections" => 4_000})

    assert {:ok, %Settings{port: 6000, instance_port: 6432, max_connections: 4_000}} =
             Settings.from_env(%{"EHOS_RELAY" => JSON.encode!(given)})
  end

  test "says why it cannot read them" do
    assert Settings.from_env(%{}) == {:error, "EHOS_RELAY is not set"}

    assert Settings.from_env(%{"EHOS_RELAY" => "[]"}) ==
             {:error, "EHOS_RELAY is not a JSON object"}

    for given <- [%{}, %{"instances" => []}, %{"instances" => "shared-rw.ehos-data.svc"}] do
      assert Settings.from_env(%{"EHOS_RELAY" => JSON.encode!(given)}) ==
               {:error, "EHOS_RELAY needs instances, a list of host names"}
    end

    for {key, value} <- [
          {"instances", [""]},
          {"instances", ["shared-rw.ehos-data.svc:5432"]},
          {"instances", ["https://shared-rw"]},
          {"instances", ["shared rw"]},
          {"instances", ["Shared-rw.ehos-data.svc"]},
          {"instances", [String.duplicate("a", 64) <> ".svc"]},
          {"instances", [5432]},
          {"port", "5433"},
          {"healthPort", 70_000},
          {"instancePort", 0},
          {"maxConnections", 100_001}
        ] do
      assert {:error, "EHOS_RELAY: instances" <> _} =
               Settings.from_env(%{"EHOS_RELAY" => JSON.encode!(Map.put(@given, key, value))})
    end
  end
end
