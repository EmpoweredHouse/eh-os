defmodule Ehos.BusProxy.ConfigTest do
  use ExUnit.Case, async: true

  import Ehos.BusProxyFixtures

  alias Ehos.BusProxy.{Config, Settings}

  @moduletag evidence: "D-206"
  @moduletag :tmp_dir

  test "reads the operator's configuration: who it is for, NATS, the publications and the consumers" do
    {:ok, config} = document() |> Jason.encode!() |> Config.parse()

    assert %Config{
             application: "billing",
             environment: "production",
             host: "ehos-nats.ehos-system.svc",
             port: 4222,
             jwt: "eyJ0eXAiOiJKV1QifQ.e30.c2ln",
             publishes: %{"billing.invoice_issued.v1" => fields},
             consumers: %{
               {"billing.ledger:inbox:refunds", "office.refund_paid.v1"} => %{
                 stream: "office",
                 durable: "billing_soffice_drefund__paid_dv1_sbilling_dledger_cinbox_crefunds"
               }
             }
           } = config

    assert fields == MapSet.new(["invoice_id", "total"])
    assert config.seed.() == seed()
    assert is_binary(config.ca)
  end

  test "holds the union of a name listed twice, as during a rollout" do
    config =
      config(%{
        "publishes" => [
          %{"name" => "billing.invoice_issued.v1", "fields" => ["invoice_id", "total"]},
          %{"name" => "billing.invoice_issued.v1", "fields" => ["invoice_id", "currency"]}
        ]
      })

    assert config.publishes == %{
             "billing.invoice_issued.v1" => MapSet.new(["invoice_id", "total", "currency"])
           }
  end

  test "never shows the user's seed or JWT when inspected" do
    shown = inspect(config())

    refute shown =~ seed()
    refute shown =~ "eyJ0eXAiOiJKV1QifQ"
    assert shown =~ "billing"
  end

  test "names the inbox the user takes replies on by its public key" do
    {:ok, keypair} = NKEYS.Keypair.from_seed(seed())

    assert Config.inbox_prefix(config()) == "_INBOX.#{NKEYS.Keypair.public_key(keypair)}."
  end

  test "says which key it cannot read, and shows no value" do
    nats = document()["nats"]

    for {overrides, message} <- [
          {%{"application" => ""}, "the configuration names no application or no environment"},
          {%{"nats" => Map.delete(nats, "seed")},
           "nats must hold url, ca, jwt and seed, each a string"},
          {%{"nats" => %{nats | "url" => "nats://ehos-nats:4222"}},
           "nats.url is not tls://<host>:<port>"},
          {%{"nats" => %{nats | "ca" => "not a certificate"}}, "nats.ca holds no certificate"},
          {%{"nats" => %{nats | "seed" => "SAnotauser"}}, "nats.seed is not a user's seed"},
          {%{"nats" => %{nats | "seed" => "SUAAAA"}}, "nats.seed is not a user's seed"},
          {%{"publishes" => [%{"name" => "billing.>", "fields" => []}]},
           "a publication's name is not a subject, or a field is not a name"},
          {%{"publishes" => [%{"name" => "billing.paid.v1"}]},
           "each publication must hold a name and a list of fields"},
          {%{
             "consumers" => [
               %{
                 "consumer" => "c",
                 "name" => "office.paid.v1",
                 "stream" => "office",
                 "durable" => "a.b"
               }
             ]
           }, "a consumer's name is not a subject, or its stream or durable is not a token"},
          {%{"consumers" => "all"}, "consumers is not a list"}
        ] do
      assert overrides |> document() |> Jason.encode!() |> Config.parse() == {:error, message}
    end

    assert Config.parse("[]") == {:error, "the configuration is not a JSON object"}
  end

  test "reads the settings from the file the environment names, with the default port", c do
    path = Path.join(c.tmp_dir, "config.json")
    File.write!(path, Jason.encode!(document()))

    assert {:ok, %Settings{port: 8080, config: %Config{application: "billing"}}} =
             Settings.from_env(%{"EHOS_BUS_PROXY_CONFIG" => path})

    assert {:ok, %Settings{port: 9090}} =
             Settings.from_env(%{
               "EHOS_BUS_PROXY_CONFIG" => path,
               "EHOS_BUS_PROXY_PORT" => "9090"
             })

    assert Settings.from_env(%{}) == {:error, "EHOS_BUS_PROXY_CONFIG is not set"}

    assert Settings.from_env(%{"EHOS_BUS_PROXY_CONFIG" => Path.join(c.tmp_dir, "none")}) ==
             {:error, "the file EHOS_BUS_PROXY_CONFIG names cannot be read"}

    assert Settings.from_env(%{"EHOS_BUS_PROXY_CONFIG" => path, "EHOS_BUS_PROXY_PORT" => "0"}) ==
             {:error, "EHOS_BUS_PROXY_PORT is not a port"}
  end
end
