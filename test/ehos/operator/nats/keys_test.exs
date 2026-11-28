defmodule Ehos.Operator.Nats.KeysTest do
  # D-206: the operator makes NATS's keys once, keeps them in a Secret of its namespace, and writes
  # the server's configuration, which the server waits for.
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.NatsJwt
  alias Ehos.Operator.KubeMock
  alias Ehos.Operator.Nats.{Keys, Nkey}

  @namespace "ehos-system"
  @now ~U[2026-11-28 12:00:00Z]
  @conn %K8s.Conn{}

  setup :verify_on_exit!

  test "on a first start it makes the keys, keeps them, and writes the server's configuration" do
    test = self()
    mock_get(fn "ehos-nats-keys" -> {:error, :not_found} end)

    expect(KubeMock, :create, fn @conn, secret ->
      send(test, {:created, secret})
      :ok
    end)

    mock_get(fn "ehos-nats-config" -> {:error, :not_found} end)

    expect(KubeMock, :apply, fn @conn, config ->
      send(test, {:applied, config})
      :ok
    end)

    assert {:ok, %Keys{} = keys} = Keys.ensure(@conn, @namespace, @now)
    assert_received {:created, secret}
    assert_received {:applied, config}

    assert secret == Keys.secret(keys, @namespace)
    assert Keys.from_secret(secret) == {:ok, keys}
    assert Nkey.kind(keys.operator) == {:ok, :operator}
    assert Nkey.kind(keys.signing) == {:ok, :operator}
    assert Nkey.kind(keys.system_account) == {:ok, :account}
    assert config == Keys.config(keys, @namespace, @now)
  end

  test "it keeps the keys it finds, and a configuration written for them" do
    keys = Keys.new()
    mock_get(fn "ehos-nats-keys" -> {:ok, Keys.secret(keys, @namespace)} end)

    mock_get(fn "ehos-nats-config" ->
      {:ok, Keys.config(keys, @namespace, ~U[2026-01-01 00:00:00Z])}
    end)

    assert Keys.ensure(@conn, @namespace, @now) == {:ok, keys}
  end

  test "it writes the configuration again when it was written from other keys, and restarts the server" do
    keys = Keys.new()
    test = self()
    mock_get(fn "ehos-nats-keys" -> {:ok, Keys.secret(keys, @namespace)} end)
    mock_get(fn "ehos-nats-config" -> {:ok, Keys.config(Keys.new(), @namespace, @now)} end)

    expect(KubeMock, :apply, fn @conn, config ->
      send(test, {:applied, config})
      :ok
    end)

    # NATS reads its operator only when it starts: each of the server's pods is started again.
    expect(KubeMock, :delete, 3, fn @conn, "v1", "Pod", @namespace, pod ->
      send(test, {:deleted, pod})
      if pod == "ehos-nats-0", do: :ok, else: {:error, :not_found}
    end)

    assert Keys.ensure(@conn, @namespace, @now) == {:ok, keys}
    assert_received {:applied, config}
    assert config == Keys.config(keys, @namespace, @now)
    assert_received {:deleted, "ehos-nats-0"}
    assert_received {:deleted, "ehos-nats-1"}
    assert_received {:deleted, "ehos-nats-2"}
  end

  test "a server it cannot restart is said" do
    keys = Keys.new()
    mock_get(fn "ehos-nats-keys" -> {:ok, Keys.secret(keys, @namespace)} end)
    mock_get(fn "ehos-nats-config" -> {:error, :not_found} end)
    expect(KubeMock, :apply, fn @conn, _config -> :ok end)
    assert Keys.ensure(@conn, @namespace, @now) == {:ok, keys}

    mock_get(fn "ehos-nats-keys" -> {:ok, Keys.secret(keys, @namespace)} end)
    mock_get(fn "ehos-nats-config" -> {:ok, Keys.config(Keys.new(), @namespace, @now)} end)
    expect(KubeMock, :apply, fn @conn, _config -> :ok end)

    expect(KubeMock, :delete, fn @conn, "v1", "Pod", @namespace, "ehos-nats-0" ->
      {:error, {:forbidden, "pods is forbidden"}}
    end)

    assert Keys.ensure(@conn, @namespace, @now) ==
             {:error, "cannot restart ehos-nats-0: pods is forbidden"}
  end

  test "keys never show their seeds when inspected" do
    keys = Keys.new()
    shown = inspect(keys)

    for seed <- [keys.operator, keys.signing, keys.system_account], do: refute(shown =~ seed)
  end

  test "when another start made them first, it takes theirs" do
    theirs = Keys.new()
    mock_get(fn "ehos-nats-keys" -> {:error, :not_found} end)
    expect(KubeMock, :create, fn @conn, _secret -> {:error, :already_exists} end)
    mock_get(fn "ehos-nats-keys" -> {:ok, Keys.secret(theirs, @namespace)} end)
    mock_get(fn "ehos-nats-config" -> {:ok, Keys.config(theirs, @namespace, @now)} end)

    assert Keys.ensure(@conn, @namespace, @now) == {:ok, theirs}
  end

  test "keys it cannot read are an error, left as they are, and never quoted" do
    secret = Keys.secret(Keys.new(), @namespace)
    swapped = put_in(secret, ["data", "system-account.seed"], secret["data"]["operator.seed"])
    mock_get(fn "ehos-nats-keys" -> {:ok, swapped} end)

    assert Keys.ensure(@conn, @namespace, @now) ==
             {:error, "ehos-nats-keys holds no account key under system-account.seed"}

    mock_get(fn "ehos-nats-keys" -> {:ok, %{"metadata" => %{}}} end)

    assert Keys.ensure(@conn, @namespace, @now) ==
             {:error, "ehos-nats-keys holds no operator key under operator.seed"}
  end

  test "the API server's refusal is said" do
    mock_get(fn "ehos-nats-keys" -> {:error, {:forbidden, "secrets is forbidden"}} end)

    assert Keys.ensure(@conn, @namespace, @now) ==
             {:error, "cannot read ehos-nats-keys: secrets is forbidden"}
  end

  test "the configuration names the operator and the system account, and preloads the system account" do
    keys = Keys.new()
    config = Keys.config(keys, @namespace, @now)
    text = Base.decode64!(config["data"]["operator.conf"])
    system = Nkey.public_key(keys.system_account)

    assert config["metadata"]["annotations"]["ehos.empowered.house/nats-operator"] ==
             Nkey.public_key(keys.operator)

    # What it was written from, without the time of its JWTs.
    assert Keys.config(keys, @namespace, ~U[2027-01-01 00:00:00Z])["metadata"] ==
             config["metadata"]

    refute Keys.config(Keys.new(), @namespace, @now)["metadata"]["annotations"] ==
             config["metadata"]["annotations"]

    [operator_jwt] = Regex.run(~r/^operator: (\S+)$/m, text, capture: :all_but_first)
    [preloaded] = Regex.run(~r/^\s+#{system}: (\S+)$/m, text, capture: :all_but_first)

    assert {:ok, %{"nats" => %{"system_account" => ^system, "signing_keys" => [signing]}}} =
             NatsJwt.verify(operator_jwt)

    assert signing == Nkey.public_key(keys.signing)
    assert {:ok, %{"sub" => ^system, "iss" => ^signing}} = NatsJwt.verify(preloaded)
    assert text =~ ~r/^system_account: #{system}$/m
    assert text =~ ~s(dir: "/data/resolver")
    assert text =~ "type: full"
  end

  test "the operator's own user belongs to the system account, and a new one is issued each time" do
    keys = Keys.new()
    user = Keys.operator_user(keys, @now)

    assert {:ok, claims} = NatsJwt.verify(user.jwt)
    assert claims["iss"] == Nkey.public_key(keys.system_account)
    assert claims["sub"] == Nkey.public_key(user.seed)
    refute Keys.operator_user(keys, @now).seed == user.seed
  end

  defp mock_get(answer) do
    expect(KubeMock, :get, fn @conn, "v1", "Secret", @namespace, name -> answer.(name) end)
  end
end
