defmodule Ehos.Operator.NatsTest do
  # D-206: the operator holds NATS's keys and connects to the server over TLS checked against the
  # data CA, as a user of the system account it issues itself. That the server answers is CI's
  # Cluster job's (test/cluster/nats_test.exs).
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.Operator.KubeMock
  alias Ehos.Operator.Nats
  alias Ehos.Operator.Nats.{Jwt, Keys, Nkey, Settings}

  @namespace "ehos-system"
  @conn %K8s.Conn{}
  @settings %Settings{host: "ehos-nats.ehos-system.svc.cluster.local", port: 4222}

  setup :verify_on_exit!

  setup do
    name = :"nats_#{System.unique_integer([:positive])}"
    allow(KubeMock, self(), fn -> GenServer.whereis(name) end)
    %{name: name, keys: Keys.new(), ca: ca()}
  end

  test "once its keys and the server's certificate are there, it connects with them", %{
    name: name,
    keys: keys,
    ca: ca
  } do
    mock_secrets(keys, [{:ok, tls_secret(ca)}])
    test = self()

    start_supervised!(
      {Nats,
       name: name, conn: @conn, settings: @settings, namespace: @namespace, connect: connect(test)}
    )

    assert_receive {:connect,
                    %{name: Ehos.Operator.Nats.Connection, connection_settings: [settings]}}

    assert Nats.keys(name) == keys

    assert %{host: "ehos-nats.ehos-system.svc.cluster.local", port: 4222, tls: true} = settings
    assert settings.ssl_opts[:verify] == :verify_peer
    assert settings.ssl_opts[:cacerts] == [ca]

    assert settings.ssl_opts[:server_name_indication] ==
             ~c"ehos-nats.ehos-system.svc.cluster.local"

    seed = settings.nkey_seed.()
    assert Nkey.kind(seed) == {:ok, :user}
    assert {:ok, claims} = Jwt.verify(settings.jwt)
    assert claims["sub"] == Nkey.public_key(seed)
    assert claims["iss"] == Nkey.public_key(keys.system_account)
  end

  test "until the server's certificate is there, it says so and tries again", %{
    name: name,
    keys: keys,
    ca: ca
  } do
    mock_secrets(keys, [{:error, :not_found}])
    mock_secrets(keys, [{:ok, tls_secret(ca)}])
    test = self()

    log =
      capture_log(fn ->
        start_supervised!(
          {Nats,
           name: name,
           conn: @conn,
           settings: @settings,
           namespace: @namespace,
           connect: connect(test),
           retry_after: 10}
        )

        assert_receive {:connect, _options}
      end)

    assert log =~ "NATS is not ready: cannot read ehos-nats-tls: not_found; trying again"
  end

  test "a certificate Secret with no CA in it is said" do
    expect(KubeMock, :get, fn @conn, "v1", "Secret", @namespace, "ehos-nats-tls" ->
      {:ok, %{"data" => %{"tls.crt" => "x"}}}
    end)

    assert Nats.ca(@conn, @namespace) ==
             {:error, "ehos-nats-tls holds no certificate under ca.crt"}
  end

  defp connect(test) do
    fn options ->
      send(test, {:connect, options})
      {:ok, spawn(fn -> Process.sleep(:infinity) end)}
    end
  end

  # The keys and a configuration written for them, then the server's certificate's Secret.
  defp mock_secrets(keys, [tls]) do
    expect(KubeMock, :get, 3, fn
      @conn, "v1", "Secret", @namespace, "ehos-nats-keys" ->
        {:ok, Keys.secret(keys, @namespace)}

      @conn, "v1", "Secret", @namespace, "ehos-nats-config" ->
        {:ok, Keys.config(keys, @namespace, DateTime.utc_now())}

      @conn, "v1", "Secret", @namespace, "ehos-nats-tls" ->
        tls
    end)
  end

  defp tls_secret(ca) do
    pem = :public_key.pem_encode([{:Certificate, ca, :not_encrypted}])
    %{"data" => %{"ca.crt" => Base.encode64(pem), "tls.crt" => "", "tls.key" => ""}}
  end

  defp ca do
    %{cert: der} = :public_key.pkix_test_root_cert(~c"EHOS test CA", [])
    der
  end
end
