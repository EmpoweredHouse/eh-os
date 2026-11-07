defmodule Ehos.Installation.SettingsTest do
  # D-90, D-128: what the installation's chart says, as config/runtime.exs set it, held to the
  # behaviour's types; the defaults of four eyes are Ehos.PromotionsFourEyesTest's. This holds with
  # EHOS_PROMOTION_FOUR_EYES unset, as in CI.
  use ExUnit.Case, async: true

  use Hammox.Protect,
    module: Ehos.Installation.SettingsImpl,
    behaviour: Ehos.Installation.Settings

  @tag evidence: "D-128"
  test "answers four eyes off where the chart sets nothing, as the behaviour types it" do
    assert four_eyes?() == false
  end
end
