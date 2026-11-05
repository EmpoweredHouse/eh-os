defmodule Ehos.Promotions.SettingsTest do
  # D-128: four eyes as config/runtime.exs set it, held to the behaviour's types; its default is
  # Ehos.PromotionsFourEyesTest's. config/runtime.exs reads the shell's environment in tests too:
  # this holds with EHOS_PROMOTION_FOUR_EYES unset, as in CI.
  use ExUnit.Case, async: true
  use Hammox.Protect, module: Ehos.Promotions.SettingsImpl, behaviour: Ehos.Promotions.Settings

  @moduletag evidence: "D-128"

  test "answers four eyes off where the chart sets nothing, as the behaviour types it" do
    assert four_eyes?() == false
  end
end
