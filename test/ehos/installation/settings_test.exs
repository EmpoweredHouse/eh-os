defmodule Ehos.Installation.SettingsTest do
  # D-90, D-128: what the installation's chart says, as config/runtime.exs set it, held to the
  # behaviour's types; the defaults of the description are Ehos.InstallationTest's, and of four eyes
  # Ehos.PromotionsFourEyesTest's. This holds with EHOS_INSTALLATION and EHOS_PROMOTION_FOUR_EYES
  # unset, as in CI.
  use ExUnit.Case, async: true

  use Hammox.Protect,
    module: Ehos.Installation.SettingsImpl,
    behaviour: Ehos.Installation.Settings

  test "answers that the installer said nothing, as the behaviour types it" do
    assert description() == %{name: nil, provider: nil, region: nil, size: nil}
  end

  @tag evidence: "D-128"
  test "answers four eyes off where the chart sets nothing, as the behaviour types it" do
    assert four_eyes?() == false
  end
end
