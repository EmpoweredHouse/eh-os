defmodule Ehos.Operator.Nats.SettingsTest do
  use ExUnit.Case, async: true

  alias Ehos.Operator.Nats.Settings

  test "reads the server's name and port from a tls:// address" do
    assert Settings.from_env(%{
             "EHOS_NATS_URL" => "tls://ehos-nats.ehos-system.svc.cluster.local:4222"
           }) ==
             {:ok, %Settings{host: "ehos-nats.ehos-system.svc.cluster.local", port: 4222}}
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
      assert {:error, message} = Settings.from_env(%{"EHOS_NATS_URL" => url})

      assert message ==
               "EHOS_NATS_URL must be tls://<host>:<port>, the NATS server the chart installs"
    end
  end
end
