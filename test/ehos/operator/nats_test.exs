defmodule Ehos.Operator.NatsTest do
  # D-206: the operator holds NATS's keys and connects to the server over TLS checked against the
  # NATS CA, as a user of the system account it issues itself. That the server answers is CI's
  # Cluster job's (test/cluster/nats_test.exs).
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.NatsJwt
  alias Ehos.Operator.KubeMock
  alias Ehos.Operator.Nats
  alias Ehos.Operator.Nats.{ConnectorMock, Keys, Nkey}

  @namespace "ehos-system"
  @conn %K8s.Conn{}

  setup :verify_on_exit!

  setup do
    name = :"nats_#{System.unique_integer([:positive])}"
    allow(KubeMock, self(), fn -> GenServer.whereis(name) end)
    allow(ConnectorMock, self(), fn -> GenServer.whereis(name) end)

    # #1937: the process that runs only on the replica that leads, as bonny's supervisor of the
    # controllers does.
    leader = :"leader_#{System.unique_integer([:positive])}"
    start_supervised!(%{id: leader, start: {Agent, :start_link, [fn -> nil end, [name: leader]]}})

    %{
      name: name,
      keys: Keys.new(),
      ca: ca(),
      leader: leader,
      settings: Ehos.NatsSettings.settings()
    }
  end

  defp start_nats(c, opts \\ []) do
    start_supervised!(
      {Nats,
       [name: c.name, conn: @conn, settings: c.settings, namespace: @namespace, leader: c.leader] ++
         opts}
    )
  end

  test "once its keys and the NATS CA are there, it connects with them",
       %{keys: keys, ca: ca} = c do
    mock_reads(keys, {:ok, ca_config_map(ca)})
    mock_connect()

    start_nats(c)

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

  test "it keeps no key in its state, which a crash report prints", %{keys: keys, ca: ca} = c do
    mock_reads(keys, {:ok, ca_config_map(ca)})
    mock_connect()

    pid = start_nats(c)

    assert_receive {:connect, _options}

    shown = inspect(:sys.get_state(pid))

    for seed <- [keys.operator, keys.signing, keys.system_account], do: refute(shown =~ seed)
  end

  test "until the NATS CA is there, it says so and tries again", %{keys: keys, ca: ca} = c do
    mock_reads(keys, {:error, :not_found})
    mock_reads(keys, {:ok, ca_config_map(ca)})
    mock_connect()

    log =
      capture_log(fn ->
        start_nats(c, retry_after: 10)
        assert_receive {:connect, _options}
      end)

    assert log =~ "NATS is not ready: cannot read ehos-nats-ca: not_found; trying again"
  end

  # #1937: only the replica that leads writes NATS's configuration and connects.
  test "acts only while the operator's controllers run on its replica",
       %{keys: keys, ca: ca} = c do
    stop_supervised!(c.leader)
    start_nats(c, retry_after: 10)
    refute_receive {:connect, _options}, 100

    mock_reads(keys, {:ok, ca_config_map(ca)})
    mock_connect()

    start_supervised!(%{
      id: c.leader,
      start: {Agent, :start_link, [fn -> nil end, [name: c.leader]]}
    })

    assert_receive {:connect, _options}
  end

  test "closes its connection when another replica leads", %{keys: keys, ca: ca} = c do
    mock_reads(keys, {:ok, ca_config_map(ca)})
    mock_connect()
    start_nats(c, retry_after: 60_000)
    assert_receive {:connect, _options}
    assert_receive {:connection, connection}
    ref = Process.monitor(connection)

    capture_log(fn ->
      stop_supervised!(c.leader)
      assert_receive {:DOWN, ^ref, :process, ^connection, :shutdown}
    end)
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
      connection = spawn(fn -> Process.sleep(:infinity) end)
      send(test, {:connection, connection})
      {:ok, connection}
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
