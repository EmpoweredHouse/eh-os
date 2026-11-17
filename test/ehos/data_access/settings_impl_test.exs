defmodule Ehos.DataAccess.SettingsImplTest do
  use ExUnit.Case, async: true

  alias Ehos.DataAccess.SettingsImpl

  # The test configuration names the namespace's default and no CA's file, as development does.
  test "answers the configured namespace, and no CA where none is mounted" do
    assert SettingsImpl.data_namespace() == "ehos-data"
    assert SettingsImpl.data_ca() == {:error, :missing}
    assert SettingsImpl.gateway_ca() == {:error, :missing}
  end
end
