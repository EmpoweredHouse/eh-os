defmodule Ehos.Operator.Nats.SettingsTest do
  # D-206: where the operator reaches NATS, and the limits of the accounts it makes there, from the
  # chart's variables.
  use ExUnit.Case, async: true

  alias Ehos.Operator.Nats.Settings

  @env %{
    "EHOS_NATS_URL" => "tls://ehos-nats.ehos-system.svc.cluster.local:4222",
    "EHOS_NATS_STORE_BYTES" => "9663676416",
    "EHOS_NATS_STREAM_MAX_BYTES" => "1073741824",
    "EHOS_NATS_STREAM_MAX_AGE_HOURS" => "168",
    "EHOS_NATS_PRODUCTION_STREAMS" => "4",
    "EHOS_NATS_PRODUCTION_CONSUMERS" => "64",
    "EHOS_NATS_EPHEMERAL_STREAMS" => "1",
    "EHOS_NATS_EPHEMERAL_CONSUMERS" => "16"
  }

  test "reads the server's name and port, the streams' limits and the accounts' from the chart's variables" do
    assert Settings.from_env(@env) == {:ok, Ehos.NatsSettings.settings()}
  end

  # D-216: with two streams more, which park what a subscriber did not take, in one stream's room
  # and 4 MiB.
  test "an account's storage is its streams and one more times the most one stream holds, and 4 MiB" do
    settings = Ehos.NatsSettings.settings()

    assert Settings.limits(settings, "production") == %{
             storage: 5 * 1_073_741_824 + 4_194_304,
             streams: 6,
             consumers: 64,
             stream_max_bytes: 1_073_741_824
           }

    assert Settings.limits(settings, "ephemeral") == %{
             storage: 2 * 1_073_741_824 + 4_194_304,
             streams: 3,
             consumers: 16,
             stream_max_bytes: 1_073_741_824
           }
  end

  test "is none when the installation runs no events" do
    assert Settings.from_env(%{}) == {:ok, nil}
    assert Settings.from_env(%{"EHOS_NATS_URL" => ""}) == {:ok, nil}
  end

  test "refuses an address that is not TLS, or has no port, without quoting it" do
    for url <- [
          "nats://ehos-nats:4222",
          "tls://ehos-nats",
          "tls://user:secret@ehos-nats:4222",
          "tls://:4222"
        ] do
      assert Settings.from_env(%{@env | "EHOS_NATS_URL" => url}) ==
               {:error,
                "EHOS_NATS_URL must be tls://<host>:<port>, the NATS server the chart installs"}
    end
  end

  test "refuses a limit that is missing or not a whole number above 0, naming its variable" do
    for variable <- Map.keys(@env) -- ["EHOS_NATS_URL"], value <- [nil, "0", "-1", "1.5", "a"] do
      env = if value, do: %{@env | variable => value}, else: Map.delete(@env, variable)
      assert Settings.from_env(env) == {:error, "#{variable} must be a whole number above 0"}
    end
  end

  test "refuses more consumers than an environment's status records" do
    for variable <- ~w(EHOS_NATS_PRODUCTION_CONSUMERS EHOS_NATS_EPHEMERAL_CONSUMERS) do
      assert Settings.from_env(%{@env | variable => "1024"}) |> elem(0) == :ok

      assert Settings.from_env(%{@env | variable => "1025"}) ==
               {:error,
                "#{variable} must be at most 1024, the consumers an environment's status records"}
    end
  end

  test "refuses limits under which one ephemeral environment's account would not fit the store" do
    assert Settings.from_env(%{@env | "EHOS_NATS_EPHEMERAL_STREAMS" => "10"}) ==
             {:error,
              "EHOS_NATS_EPHEMERAL_STREAMS plus one, times EHOS_NATS_STREAM_MAX_BYTES, plus " <>
                "4 MiB, must fit EHOS_NATS_STORE_BYTES: one ephemeral environment's account " <>
                "must fit the server's store"}
  end
end
