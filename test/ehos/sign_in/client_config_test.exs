defmodule Ehos.SignIn.ClientConfigTest do
  # D-113: the installation's limits replace D-66's for every workload's client, and the terminal's
  # stay its own.
  use ExUnit.Case, async: true

  alias Ehos.SignIn
  alias Ehos.SignIn.{Client, SettingsMock}

  @moduletag evidence: "D-113"

  test "a workload's limits are the installation's, and the terminal's are unchanged" do
    terminal = Client.limits(:terminal)
    mock_workload_limits(%{absolute: 2_592_000, idle: 1_209_600})

    assert Client.limits(:workload) == %{absolute: 2_592_000, idle: 1_209_600}
    assert SignIn.absolute_limit_seconds() == 2_592_000
    assert Client.limits(:terminal) == terminal
  end

  describe "the settings' implementation" do
    use Hammox.Protect, module: Ehos.SignIn.SettingsImpl, behaviour: Ehos.SignIn.Settings

    test "answers what config/runtime.exs set, as the behaviour types it" do
      assert workload_limits() ==
               Application.fetch_env!(:ehos, Client)[:workload_limits]
    end
  end

  defp mock_workload_limits(limits),
    do: Hammox.stub(SettingsMock, :workload_limits, fn -> limits end)
end
