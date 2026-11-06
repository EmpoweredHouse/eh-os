defmodule Ehos.Telemetry.SettingsTest do
  # #464, D-97: the telemetry's settings as config/runtime.exs reads them, their defaults in
  # Ehos.Telemetry.from_env!/1 (D-160), and the implementation held to the behaviour's types.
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

  # What the node's environment gives, a store or none: a developer's shell may name one. The
  # comparison is not printed, so a failure never shows the store's address in CI's log.
  test "answers what config/runtime.exs read from the environment, as the behaviour types them" do
    read = [store: store(), timings: timings(), heartbeat: heartbeat()]
    as_read? = read == Ehos.Telemetry.from_env!(System.get_env())

    assert as_read?, "the settings differ from what from_env!/1 reads from the environment"
  end
end
