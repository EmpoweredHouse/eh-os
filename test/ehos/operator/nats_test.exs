defmodule Ehos.Operator.NatsTest do
  # D-206: the operator holds NATS's keys and connects to the server over TLS checked against the
  # data CA, as a user of the system account it issues itself. That the server answers is CI's
  # Cluster job's (test/cluster/nats_test.exs).
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.NatsJwt
  alias Ehos.Operator.KubeMock
  alias Ehos.Operator.Nats
  alias Ehos.Operator.Nats.{ConnectorMock, Keys, Nkey, Settings}

  @namespace "ehos-system"
  @conn %K8s.Conn{}
  @settings %Settings{host: "ehos-nats.ehos-system.svc.cluster.local", port: 4222}

  setup :verify_on_exit!

  setup do
    name = :"nats_#{System.unique_integer([:positive])}"
    allow(KubeMock, self(), fn -> GenServer.whereis(name) end)
    allow(ConnectorMock, self(), fn -> GenServer.whereis(name) end)
    %{name: name, keys: Keys.new(), ca: ca()}
  end

  test "once its keys and the data CA are there, it connects with them", %{
    name: name,
    keys: keys,
    ca: ca
  } do
    mock_reads(keys, {:ok, ca_config_map(ca)})
    mock_connect()

    start_supervised!({Nats, name: name, conn: @conn, settings: @settings, namespace: @namespace})

    assert_receive {:connect,
                    %{name: Ehos.Operator.Nats.Connection, connection_settings: [settings]}}

    assert %{host: "ehos-nats.ehos-system.svc.cluster.local", port: 4222, tls: true} = settings
    assert settings.ssl_opts[:verify] == :verify_peer
    assert settings.ssl_opts[:cacerts] == [ca]

    assert settings.ssl_opts[:server_name_indication] ==
             ~c"ehos-nats.ehos-system.svc.cluster.local"

    seed = settings.nkey_seed.()
    assert Nkey.kind(seed) == {:ok, :user}
    assert {:ok, claims} = NatsJwt.verify(settings.jwt)
    assert claims["sub"] == Nkey.public_key(seed)
    assert claims["iss"] == Nkey.public_key(keys.system_account)
  end

  test "it keeps no key in its state, which a crash report prints", %{
    name: name,
    keys: keys,
    ca: ca
  } do
    mock_reads(keys, {:ok, ca_config_map(ca)})
    mock_connect()

    pid =
      start_supervised!(
        {Nats, name: name, conn: @conn, settings: @settings, namespace: @namespace}
      )

    assert_receive {:connect, _options}

    shown = inspect(:sys.get_state(pid))

    for seed <- [keys.operator, keys.signing, keys.system_account], do: refute(shown =~ seed)
  end

  test "until the data CA is there, it says so and tries again", %{
    name: name,
    keys: keys,
    ca: ca
  } do
    mock_reads(keys, {:error, :not_found})
    mock_reads(keys, {:ok, ca_config_map(ca)})
    mock_connect()

    log =
      capture_log(fn ->
        start_supervised!(
          {Nats,
           name: name, conn: @conn, settings: @settings, namespace: @namespace, retry_after: 10}
        )

        assert_receive {:connect, _options}
      end)

    assert log =~ "NATS is not ready: cannot read ehos-nats-ca: not_found; trying again"
  end

  test "a copy of the CA with no certificate in it is said" do
    expect(KubeMock, :get, fn @conn, "v1", "ConfigMap", @namespace, "ehos-nats-ca" ->
      {:ok, %{"data" => %{"other" => "x"}}}
    end)

    assert Nats.ca(@conn, @namespace) ==
             {:error, "ehos-nats-ca holds no certificate under ca.crt"}
  end

  defp mock_connect do
    test = self()

    expect(ConnectorMock, :start_link, fn options ->
      send(test, {:connect, options})
      {:ok, spawn(fn -> Process.sleep(:infinity) end)}
    end)
  end

  # The keys, a configuration written from them, then the CA's copy.
  defp mock_reads(keys, ca) do
    expect(KubeMock, :get, 3, fn
      @conn, "v1", "Secret", @namespace, "ehos-nats-keys" ->
        {:ok, Keys.secret(keys, @namespace)}

      @conn, "v1", "Secret", @namespace, "ehos-nats-config" ->
        {:ok, Keys.config(keys, @namespace, DateTime.utc_now())}

      @conn, "v1", "ConfigMap", @namespace, "ehos-nats-ca" ->
        ca
    end)
  end

  defp ca_config_map(ca),
    do: %{"data" => %{"ca.crt" => :public_key.pem_encode([{:Certificate, ca, :not_encrypted}])}}

  defp ca do
    %{cert: der} = :public_key.pkix_test_root_cert(~c"EHOS test CA", [])
    der
  end
end
