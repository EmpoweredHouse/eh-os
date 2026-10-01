defmodule Ehos.Credentials.LifetimeTest do
  # One test configures a shorter maximum for the whole node.
  use ExUnit.Case, async: false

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

  test "the governance plane does not start when its maximum is shorter than its lifetime" do
    config = Application.fetch_env!(:ehos, Credentials)
    on_exit(fn -> Application.put_env(:ehos, Credentials, config) end)
    Application.put_env(:ehos, Credentials, Keyword.put(config, :max_lifetime, 300))

    assert Application.fetch_env!(:ehos, :role) == :governance
    assert {:error, reason} = Ehos.Application.start(:normal, [])
    assert reason =~ "/.well-known/ehos-issuer"
  end

  test "the operator does not check what only the governance plane publishes" do
    assert Ehos.Application.preflight(:operator) == :ok
  end
end
