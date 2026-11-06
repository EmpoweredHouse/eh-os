defmodule Ehos.Telemetry.SettingsTest do
  # #464, D-97: the telemetry's settings as config/runtime.exs set them, and the constants a test
  # changes, held to the behaviour's types (D-160). The store's defaults are Ehos.TelemetryTest's.
  use ExUnit.Case, async: true
  use Hammox.Protect, module: Ehos.Telemetry.SettingsImpl, behaviour: Ehos.Telemetry.Settings

  @moduletag evidence: "D-97"

  # What the node's environment gives, a store or none: a developer's shell may name one. The
  # comparison is not printed, so a failure never shows the store's address in CI's log.
  test "answers the store config/runtime.exs read from the environment" do
    as_read? = [store: store()] == Ehos.Telemetry.from_env!(System.get_env())

    assert as_read?, "the store differs from what from_env!/1 reads from the environment"
  end

  test "answers that a tail lasts an hour, asks every 15 seconds and gives the store 10" do
    assert timings() == %{lasts: 3_600_000, check_every: 15_000, answer_within: 10_000}
  end

  test "answers that the API's tail sends a heartbeat every 15 seconds" do
    assert heartbeat() == 15_000
  end
end
