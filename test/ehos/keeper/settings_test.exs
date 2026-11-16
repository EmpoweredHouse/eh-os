defmodule Ehos.Keeper.SettingsTest do
  use ExUnit.Case, async: true

  alias Ehos.Keeper.Settings

  doctest Settings

  @moduletag evidence: "D-171"

  @env %{"EHOS_KEEPER_INSTANCES" => "shared", "EHOS_KEEPER_CERTIFICATES" => "/etc/ehos/keeper"}

  test "reads the instances and the certificates' directory, with the fixed times" do
    assert Settings.from_env(@env) ==
             {:ok,
              %Settings{
                instances: ["shared"],
                certificates: "/etc/ehos/keeper",
                interval: 5_000,
                connect_timeout: 3_000,
                statement_timeout: 3_000
              }}
  end

  test "refuses what it cannot read, naming the variable and never its value" do
    for {changes, message} <- [
          {%{"EHOS_KEEPER_INSTANCES" => nil}, "EHOS_KEEPER_INSTANCES is not set"},
          {%{"EHOS_KEEPER_INSTANCES" => ","}, "EHOS_KEEPER_INSTANCES names no instance"},
          {%{"EHOS_KEEPER_INSTANCES" => "shared,Trial"},
           "EHOS_KEEPER_INSTANCES must be instances' names, separated by commas"},
          {%{"EHOS_KEEPER_INSTANCES" => "shared,ehos pods"},
           "EHOS_KEEPER_INSTANCES must be instances' names, separated by commas"},
          {%{"EHOS_KEEPER_INSTANCES" => "shared,shared"},
           "EHOS_KEEPER_INSTANCES names an instance twice"},
          {%{"EHOS_KEEPER_CERTIFICATES" => nil}, "EHOS_KEEPER_CERTIFICATES is not set"},
          {%{"EHOS_KEEPER_CERTIFICATES" => "keeper"},
           "EHOS_KEEPER_CERTIFICATES must be an absolute directory"}
        ] do
      env = @env |> Map.merge(changes) |> Map.reject(fn {_key, value} -> value == nil end)
      assert Settings.from_env(env) == {:error, message}
    end
  end

  test "names each instance's headless Service, the name its certificate is checked against, and its directory" do
    {:ok, settings} = Settings.from_env(@env)

    assert Settings.pods_service("shared") == "ehos-pods-shared"
    assert Settings.server_name("shared") == "shared-r"
    assert Settings.certificate_dir(settings, "shared") == "/etc/ehos/keeper/shared"
  end
end
