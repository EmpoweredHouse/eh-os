defmodule Ehos.Environments.SettingsTest do
  # D-160: the environments' settings as config/runtime.exs set them, held to the behaviour's types;
  # their defaults are Ehos.Environments.EphemeralTest's and Ehos.Environments.QuotasTest's.
  use ExUnit.Case, async: true

  use Hammox.Protect,
    module: Ehos.Environments.SettingsImpl,
    behaviour: Ehos.Environments.Settings

  test "answers what config/runtime.exs set, as the behaviour types it" do
    assert {ephemeral(), quotas()} ==
             {Application.fetch_env!(:ehos, Ehos.Environments.Ephemeral)[:settings],
              Application.fetch_env!(:ehos, Ehos.Environments.Quotas)[:settings]}
  end
end
