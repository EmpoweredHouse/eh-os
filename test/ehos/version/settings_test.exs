defmodule Ehos.Version.SettingsTest do
  # D-91: the build's commit as config/runtime.exs set it, held to the behaviour's types; its
  # default is Ehos.Version's doctest. This holds with EHOS_COMMIT unset, as in a test run.
  use ExUnit.Case, async: true
  use Hammox.Protect, module: Ehos.Version.SettingsImpl, behaviour: Ehos.Version.Settings

  test "answers no commit where the build gave none, as the behaviour types it" do
    assert commit() == nil
  end
end
