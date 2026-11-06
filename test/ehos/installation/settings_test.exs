defmodule Ehos.Installation.SettingsTest do
  # D-90: what the installation's chart says, as config/runtime.exs set it, held to the behaviour's
  # types; its defaults are Ehos.InstallationTest's. This holds with EHOS_INSTALLATION unset, as in
  # CI.
  use ExUnit.Case, async: true

  use Hammox.Protect,
    module: Ehos.Installation.SettingsImpl,
    behaviour: Ehos.Installation.Settings

  test "answers that the installer said nothing, as the behaviour types it" do
    assert description() == %{name: nil, provider: nil, region: nil, size: nil}
  end
end
