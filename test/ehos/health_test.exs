defmodule Ehos.HealthTest do
  use ExUnit.Case, async: true

  import Hammox

  setup :verify_on_exit!

  test "ready/0 asks the configured implementation" do
    expect(Ehos.HealthMock, :ready, fn -> {:error, "not yet"} end)

    assert Ehos.Health.ready() == {:error, "not yet"}
  end
end
