defmodule Ehos.Credentials.LifetimeTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Ehos.Credentials

  @moduletag evidence: "D-44"

  setup {Ehos.SettingsStubs, :real}

  test "the configured maximum covers the lifetime EHOS issues" do
    assert Credentials.max_lifetime_seconds() >= Credentials.lifetime_seconds()
    assert Credentials.check_lifetime(Credentials.max_lifetime_seconds()) == :ok
    assert Ehos.Application.preflight(:governance) == :ok
  end

  test "a published maximum shorter than the issued lifetime is refused, and says why" do
    assert {:error, reason} = Credentials.check_lifetime(600, 300)
    assert reason =~ "600"
    assert reason =~ "300"

    assert {:error, _reason} = Credentials.check_lifetime(600, nil)
    assert {:error, _reason} = Credentials.check_lifetime(600, "900")
    assert Credentials.check_lifetime(600, 900) == :ok
  end

  test "the governance plane does not start when its maximum is shorter than its lifetime, and logs why" do
    credentials = [max_lifetime: 300, issuer: "https://ehos.test"]

    log =
      capture_log(fn ->
        send(self(), {:started, Ehos.Application.start(:normal, credentials: credentials)})
      end)

    assert_received {:started, {:error, reason}}
    assert is_binary(reason) and reason =~ "/.well-known/ehos-issuer"
    assert log =~ "EHOS does not start: " <> reason
  end

  test "the published maximum is a value of its own, not the issued lifetime" do
    mock_max_lifetime(1_200)
    assert Credentials.max_lifetime_seconds() == 1_200
    assert Credentials.issuer_document()["credential_max_lifetime"] == 1_200
  end

  test "the operator does not check what only the governance plane publishes" do
    assert Ehos.Application.preflight(:operator) == :ok
  end

  defp mock_max_lifetime(seconds),
    do: Hammox.stub(Ehos.Credentials.SettingsMock, :max_lifetime, fn -> seconds end)
end
