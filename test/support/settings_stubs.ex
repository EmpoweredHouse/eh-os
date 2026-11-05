defmodule Ehos.SettingsStubs do
  @moduledoc """
  The settings mocks answering as their implementations do, from the test configuration (D-160).
  `Ehos.DataCase` and `EhosWeb.ConnCase` call `real/1` for every test; a test on `ExUnit.Case`
  that reaches a setting calls it in `setup`. A test then stubs or expects the one setting it is
  about.

  Four eyes is stubbed on, as the tests of promotion prove it; `config/runtime.exs` writes it off.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  @doc "Stubs each settings mock with its implementation, for `setup`."
  @spec real(map()) :: :ok
  def real(_context \\ %{}) do
    Hammox.stub_with(Ehos.Mailer.SettingsMock, Ehos.Mailer.SettingsImpl)
    Hammox.stub_with(Ehos.Mailer.DeliveryMock, Ehos.Mailer.DeliveryImpl)
    Hammox.stub_with(Ehos.Environments.SettingsMock, Ehos.Environments.SettingsImpl)
    Hammox.stub_with(Ehos.SignIn.SettingsMock, Ehos.SignIn.SettingsImpl)
    Hammox.stub_with(Ehos.Installation.SettingsMock, Ehos.Installation.SettingsImpl)
    Hammox.stub_with(Ehos.Version.SettingsMock, Ehos.Version.SettingsImpl)
    Hammox.stub_with(Ehos.Credentials.SettingsMock, Ehos.Credentials.SettingsImpl)
    Hammox.stub(Ehos.Promotions.SettingsMock, :four_eyes?, fn -> true end)
    :ok
  end
end
