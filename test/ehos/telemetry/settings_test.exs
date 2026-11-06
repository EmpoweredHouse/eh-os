defmodule Ehos.Telemetry.SettingsTest do
  # #464, D-97: the telemetry's settings as config/runtime.exs reads them, their defaults in
  # Ehos.Telemetry.from_env!/1 (D-160), and the implementation held to the behaviour's types. The
  # last holds with EHOS_TELEMETRY_STORE_URL unset, as in CI.
  use ExUnit.Case, async: true
  use Hammox.Protect, module: Ehos.Telemetry.SettingsImpl, behaviour: Ehos.Telemetry.Settings

  @moduletag evidence: "D-97"

  doctest Ehos.Telemetry, only: [from_env!: 1]

  test "reads the store from its address and its password's file" do
    env = %{
      "EHOS_TELEMETRY_STORE_URL" => "http://logs.ehos-system.svc:9428",
      "EHOS_TELEMETRY_STORE_PASSWORD_FILE" => "/etc/ehos/telemetry/password"
    }

    assert Ehos.Telemetry.from_env!(env)[:store] ==
             %{
               url: "http://logs.ehos-system.svc:9428",
               password_file: "/etc/ehos/telemetry/password"
             }
  end

  test "refuses a store's address without its password's file, naming what is missing" do
    assert_raise ArgumentError,
                 "EHOS_TELEMETRY_STORE_PASSWORD_FILE is required when EHOS_TELEMETRY_STORE_URL is set",
                 fn ->
                   Ehos.Telemetry.from_env!(%{"EHOS_TELEMETRY_STORE_URL" => "http://logs:9428"})
                 end
  end

  test "answers no store, and the tail's timings, as the behaviour types them" do
    assert {store(), timings(), heartbeat()} ==
             {nil, %{lasts: 3_600_000, check_every: 15_000, answer_within: 10_000}, 15_000}
  end
end
