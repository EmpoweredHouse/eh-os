defmodule Ehos.BusProxyFixtures do
  @moduledoc """
  A bus proxy's configuration as the operator would write it, for `billing` in `production`: it
  publishes `billing.invoice_issued.v1` with `invoice_id` and `total`, and its ledger takes
  `office.refund_paid.v1` from `office`'s stream.
  """

  use Boundary, top_level?: true, check: [out: false]

  alias Ehos.BusProxy.{Config, Proxy}
  alias Ehos.Operator.Nats.Nkey

  @doc "The configuration's document, with `overrides` merged into its top level."
  @spec document(map()) :: map()
  def document(overrides \\ %{}) do
    Map.merge(
      %{
        "application" => "billing",
        "environment" => "production",
        "nats" => %{
          "url" => "tls://ehos-nats.ehos-system.svc:4222",
          "ca" => ca_pem(),
          "jwt" => "eyJ0eXAiOiJKV1QifQ.e30.c2ln",
          "seed" => seed()
        },
        "publishes" => [
          %{"name" => "billing.invoice_issued.v1", "fields" => ["invoice_id", "total"]}
        ],
        "consumers" => [
          %{
            "consumer" => "billing.ledger:inbox:refunds",
            "name" => "office.refund_paid.v1",
            "stream" => "office",
            "durable" => "billing_soffice_drefund__paid_dv1_sbilling_dledger_cinbox_crefunds"
          }
        ]
      },
      overrides
    )
  end

  @doc "The configuration `document/1` describes, read."
  @spec config(map()) :: Config.t()
  def config(overrides \\ %{}) do
    {:ok, config} = overrides |> document() |> Jason.encode!() |> Config.parse()
    config
  end

  @doc """
  A proxy for `config/1`, its polls in a registry the test starts under a name of its own, and its
  connection named `:bus_proxy_test_connection`.
  """
  @spec proxy(map()) :: Proxy.t()
  def proxy(overrides \\ %{}) do
    polls = :"bus_proxy_polls_#{System.unique_integer([:positive])}"
    ExUnit.Callbacks.start_supervised!({Registry, keys: :unique, name: polls})

    config = config(overrides)

    %Proxy{
      config: config,
      inbox_prefix: Config.inbox_prefix(config),
      connection: :bus_proxy_test_connection,
      polls: polls,
      publishing: :atomics.new(1, signed: true),
      max_publishing: 1,
      body_ms: 30_000
    }
  end

  @doc "A user's seed, the same in every test, so a test can name the inbox it implies."
  @spec seed() :: String.t()
  def seed, do: Nkey.from_raw(:user, :binary.copy(<<7>>, 32))

  @doc "A CA's certificate in PEM."
  @spec ca_pem() :: String.t()
  def ca_pem do
    %{cert: der} = :public_key.pkix_test_root_cert(~c"bus proxy test CA", [])
    :public_key.pem_encode([{:Certificate, der, :not_encrypted}])
  end
end
