defmodule Ehos.Credentials.SettingsTest do
  # D-33, D-44: the credentials' settings as the test configuration sets them, held to the
  # behaviour's types.
  use ExUnit.Case, async: true
  use Hammox.Protect, module: Ehos.Credentials.SettingsImpl, behaviour: Ehos.Credentials.Settings

  @moduletag evidence: "D-44"

  test "answers the issuer and the maximum the configuration set, as the behaviour types it" do
    assert {issuer(), max_lifetime()} == {"https://ehos.test", 600}
  end
end
