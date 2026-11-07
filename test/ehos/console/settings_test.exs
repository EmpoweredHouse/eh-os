defmodule Ehos.Console.SettingsTest do
  # D-33, D-90: EHOS's public URL and what the installer said the installation is, as the test
  # configuration and config/runtime.exs set them, held to the behaviour's types. This holds with
  # EHOS_INSTALLATION unset, as in CI.
  use ExUnit.Case, async: true
  use Hammox.Protect, module: Ehos.Console.SettingsImpl, behaviour: Ehos.Console.Settings

  @moduletag evidence: "D-90"

  test "answers the URL and that the installer said nothing, as the behaviour types it" do
    assert {url(), description()} ==
             {"https://ehos.test", %{name: nil, provider: nil, region: nil, size: nil}}
  end
end
