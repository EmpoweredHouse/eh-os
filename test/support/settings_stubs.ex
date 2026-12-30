defmodule Ehos.SettingsStubs do
  @moduledoc """
  The settings mocks answering as their implementations do, from the test configuration (D-160).
  `Ehos.DataCase` calls `real/0` for every test, `EhosWeb.ConnCase`'s included. A test on
  `ExUnit.Case` that reaches a setting calls it in `setup`: `setup {Ehos.SettingsStubs, :real}`. A test then stubs or expects the one setting it is
  about.

  Four eyes is stubbed on, as the tests of promotion prove it; `config/runtime.exs` writes it off.
  The prefixes an environment runs images from are the registries the tests' images are under.
  The operator's settings for environments are the chart's defaults (`Ehos.OperatorSettings`), and
  it runs no events.
  """

  @image_prefixes [
    "ghcr.io/",
    "registry.example/",
    "registry.example.com/",
    "k3d-ehos-registry.localhost:5111/",
    "quay.io/"
  ]

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  @doc "Stubs each settings mock with its implementation, for `setup`."
  @spec real(map()) :: :ok
  def real(_context \\ %{}) do
    Hammox.stub_with(Ehos.Mailer.SettingsMock, Ehos.Mailer.SettingsImpl)
    Hammox.stub_with(Ehos.Mailer.DeliveryMock, Ehos.Mailer.DeliveryImpl)
    Hammox.stub_with(Ehos.Environments.SettingsMock, Ehos.Environments.SettingsImpl)
    Hammox.stub_with(Ehos.SignIn.SettingsMock, Ehos.SignIn.SettingsImpl)
    Hammox.stub_with(Ehos.EiRecipients.SettingsMock, Ehos.EiRecipients.SettingsImpl)
    Hammox.stub_with(Ehos.Installation.SettingsMock, Ehos.Installation.SettingsImpl)
    Hammox.stub_with(Ehos.Licensing.ReleaseMock, Ehos.Licensing.ReleaseImpl)
    Hammox.stub_with(Ehos.Licensing.ServerMock, Ehos.Licensing.ServerImpl)
    Hammox.stub_with(Ehos.Console.SettingsMock, Ehos.Console.SettingsImpl)
    Hammox.stub_with(Ehos.DataAccess.SettingsMock, Ehos.DataAccess.SettingsImpl)
    Hammox.stub_with(Ehos.Version.SettingsMock, Ehos.Version.SettingsImpl)
    Hammox.stub_with(Ehos.Credentials.SettingsMock, Ehos.Credentials.SettingsImpl)
    Hammox.stub_with(Ehos.Telemetry.SettingsMock, Ehos.Telemetry.SettingsImpl)
    Hammox.stub(Ehos.Installation.SettingsMock, :four_eyes?, fn -> true end)
    # D-240: the tests' database has no TLS, but the pages are tested as the chart's default has
    # it; a test of the warning stubs another value.
    Hammox.stub(Ehos.Installation.SettingsMock, :database_channel_binding, fn -> :require end)
    # D-237: the registries the tests' images are under; a test of the refusal stubs fewer.
    Hammox.stub(Ehos.Installation.SettingsMock, :allowed_image_prefixes, fn -> @image_prefixes end)

    Hammox.stub(Ehos.Operator.SettingsMock, :environment, &Ehos.OperatorSettings.environment/0)
    # D-206: the chart runs no events unless it is asked to, as the test configuration does.
    Hammox.stub(Ehos.Operator.SettingsMock, :nats, fn -> nil end)
    Hammox.stub_with(Ehos.Authority.LockScopeMock, Ehos.Authority.LockScopeImpl)
    Hammox.stub_with(EhosWeb.SettingsMock, EhosWeb.SettingsImpl)
    Hammox.stub_with(Ehos.Cluster.SecretStoreSettingsMock, Ehos.Cluster.SecretStoreSettingsImpl)

    Hammox.stub_with(
      Ehos.DeploymentIdentities.GitHubAppMock,
      Ehos.DeploymentIdentities.GitHubAppImpl
    )

    :ok
  end
end
