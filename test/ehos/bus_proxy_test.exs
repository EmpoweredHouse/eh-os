defmodule Ehos.BusProxyTest do
  use ExUnit.Case, async: true

  import Ehos.BusProxyFixtures

  alias Ehos.BusProxy
  alias Ehos.BusProxy.{NatsMock, Proxy, Router, Settings}

  @moduletag evidence: "D-206"

  test "starts the polls' registry, its NATS connection as its user, and its listener" do
    settings = %Settings{port: 9090, config: config()}

    assert [
             {Registry, keys: :unique, name: Ehos.BusProxy.Polls},
             %{id: :nats, start: {NatsMock, :start_link, [nats]}},
             {Bandit, bandit}
           ] = BusProxy.children(settings: settings)

    assert %{name: Ehos.BusProxy.Connection, connection_settings: [connection]} = nats

    assert %{
             host: "ehos-nats.ehos-system.svc",
             port: 4222,
             tls: true,
             jwt: "eyJ0eXAiOiJKV1QifQ.e30.c2ln",
             no_responders: true,
             name: "ehos-bus-proxy-billing-production"
           } = connection

    assert connection.nkey_seed.() == seed()
    assert connection.inbox_prefix == Ehos.BusProxy.Config.inbox_prefix(settings.config)
    assert Keyword.fetch!(connection.ssl_opts, :verify) == :verify_peer
    assert Keyword.fetch!(connection.ssl_opts, :cacerts) == [settings.config.ca]

    assert {Router, %Proxy{connection: Ehos.BusProxy.Connection, max_publishing: 4}} =
             Keyword.fetch!(bandit, :plug)

    assert Keyword.fetch!(bandit, :port) == 9090
  end

  test "shows no credential in what its listener is started with" do
    [_registry, _nats, {Bandit, bandit}] =
      BusProxy.children(settings: %Settings{port: 9090, config: config()})

    refute inspect(bandit) =~ seed()
    refute inspect(bandit) =~ "eyJ0eXAiOiJKV1QifQ"
  end

  test "does not start on settings it could not read, and says why" do
    assert_raise RuntimeError,
                 "cannot start the bus proxy: EHOS_BUS_PROXY_CONFIG is not set",
                 fn ->
                   BusProxy.children(settings_error: "EHOS_BUS_PROXY_CONFIG is not set")
                 end
  end
end
