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

  # start/2 is started(role, preflight(role)); a refusal is held here in its two halves.
  test "a maximum shorter than the lifetime is refused, and a refused start is logged with why" do
    assert {:error, reason} =
             Ehos.Application.preflight(:governance,
               max_lifetime: 300,
               issuer: "https://ehos.test"
             )

    assert reason =~ "/.well-known/ehos-issuer"

    log =
      capture_log(fn ->
        send(self(), {:started, Ehos.Application.started(:governance, {:error, reason})})
      end)

    assert_received {:started, {:error, ^reason}}
    assert log =~ "EHOS does not start: " <> reason
  end

  test "the governance plane does not start when its maximum or its issuer is left out" do
    assert {:error, maximum} =
             Ehos.Application.preflight(:governance, issuer: "https://ehos.test")

    assert maximum =~ "is nil"

    assert {:error, issuer} = Ehos.Application.preflight(:governance, max_lifetime: 600)
    assert issuer =~ "the credentials' issuer"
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
