defmodule Ehos.Credentials.LifetimeTest do
  # Its tests configure the node's credentials and role, which every async test reads: not async.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Ehos.Credentials

  @moduletag evidence: "D-44"

  test "the configured maximum covers the lifetime EHOS issues" do
    assert Credentials.max_lifetime_seconds() >= Credentials.lifetime_seconds()
    assert Credentials.check_lifetime() == :ok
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
    configure(:max_lifetime, 300)
    role = Application.fetch_env!(:ehos, :role)
    on_exit(fn -> Application.put_env(:ehos, :role, role) end)
    Application.put_env(:ehos, :role, :governance)

    log = capture_log(fn -> send(self(), {:started, Ehos.Application.start(:normal, [])}) end)

    assert_received {:started, {:error, reason}}
    assert is_binary(reason) and reason =~ "/.well-known/ehos-issuer"
    assert log =~ "EHOS does not start: " <> reason
  end

  test "the published maximum is a value of its own, not the issued lifetime" do
    configure(:max_lifetime, 1_200)
    assert Credentials.max_lifetime_seconds() == 1_200
    assert Credentials.issuer_document()["credential_max_lifetime"] == 1_200

    configure(:max_lifetime, :unset)
    assert_raise KeyError, fn -> Credentials.max_lifetime_seconds() end
    assert {:error, reason} = Ehos.Application.preflight(:governance)
    assert reason =~ "nil"
  end

  test "the operator does not check what only the governance plane publishes" do
    assert Ehos.Application.preflight(:operator) == :ok
  end

  defp configure(key, value) do
    config = Application.fetch_env!(:ehos, Credentials)
    on_exit(fn -> Application.put_env(:ehos, Credentials, config) end)

    config =
      if value == :unset, do: Keyword.delete(config, key), else: Keyword.put(config, key, value)

    Application.put_env(:ehos, Credentials, config)
  end
end
