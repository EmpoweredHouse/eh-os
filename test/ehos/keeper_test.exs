defmodule Ehos.KeeperTest do
  use ExUnit.Case, async: true

  alias Ehos.Keeper.{Instance, Settings}

  @moduletag evidence: "D-171"

  test "starts one process per instance the settings name" do
    settings = %Settings{instances: ["shared", "trial"], certificates: "/etc/ehos/keeper"}

    assert Ehos.Keeper.children(settings: settings) == [
             %{
               id: {Instance, "shared"},
               start: {Instance, :start_link, [[instance: "shared", settings: settings]]}
             },
             %{
               id: {Instance, "trial"},
               start: {Instance, :start_link, [[instance: "trial", settings: settings]]}
             }
           ]
  end

  test "does not start on settings it refused, and says why" do
    assert_raise RuntimeError,
                 "cannot start the keeper: EHOS_KEEPER_INSTANCES is not set",
                 fn ->
                   Ehos.Keeper.children(settings_error: "EHOS_KEEPER_INSTANCES is not set")
                 end
  end

  test "starts nothing when told so, as a test of the tree is" do
    assert Ehos.Keeper.children(instances: false) == []
  end
end
