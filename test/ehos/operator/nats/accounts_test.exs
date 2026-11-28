defmodule Ehos.Operator.Nats.AccountsTest do
  # D-206 (#1949): an environment's NATS account, made with its type's limits, within the server's
  # store, and removed with its streams. That the server takes them is CI's Cluster job's
  # (test/cluster/nats_accounts_test.exs).
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.NatsJwt
  alias Ehos.Operator.KubeMock
  alias Ehos.Operator.Nats.{Accounts, ConnectorMock, Keys, Nkey}

  @moduletag evidence: "D-206"

  @namespace "ehos-system"
  @conn %K8s.Conn{}
  @now ~U[2026-11-28 12:00:00Z]
  @mib 1_048_576

  setup :verify_on_exit!

  setup do
    %{keys: Keys.new(), settings: Ehos.NatsSettings.settings()}
  end

  describe "making an environment's account" do
    test "records its storage, then pushes it, signed, with its type's limits", c do
      mock_keys(c.keys)
      expect_recorded("staging", 8 * 256 * @mib)
      expect_pushed(~s({"data":{"code":200,"message":"jwt updated"}}))

      assert Accounts.ensure(
               @conn,
               environment("staging", "uid-1", "production"),
               c.settings,
               @now
             ) ==
               :ok

      assert_received {:pushed, jwt}
      assert {:ok, claims} = NatsJwt.verify(jwt)
      assert claims["iss"] == Nkey.public_key(c.keys.signing)
      assert claims["sub"] == Nkey.public_key(Keys.account(c.keys, "uid-1"))
      assert claims["name"] == "staging"
      assert claims["nats"]["limits"]["disk_storage"] == 8 * 256 * @mib
      assert claims["nats"]["limits"]["streams"] == 8
      assert claims["nats"]["limits"]["consumer"] == 64
      assert claims["nats"]["limits"]["disk_max_stream_bytes"] == 256 * @mib
    end

    test "records nothing again for an account it recorded, and pushes it again", c do
      mock_keys(c.keys)
      expect_pushed(~s({"data":{"code":200}}))

      recorded =
        put_in(environment("staging", "uid-1", "production")["status"], %{
          "eventsAccountBytes" => 8 * 256 * @mib
        })

      assert Accounts.ensure(@conn, recorded, c.settings, @now) == :ok
    end

    test "makes an ephemeral environment's account that fits beside the others", c do
      expect_environments([{"uid-2", 8 * 256 * @mib}, {"uid-3", 256 * @mib}, {"uid-4", nil}])
      mock_keys(c.keys)
      expect_recorded("try-1", 256 * @mib)
      expect_pushed(~s({"data":{"code":200}}))

      assert Accounts.ensure(@conn, environment("try-1", "uid-1", "ephemeral"), c.settings, @now) ==
               :ok
    end

    test "refuses an ephemeral environment's account that does not fit, and pushes nothing" do
      settings = Ehos.NatsSettings.settings(%{store_bytes: 1024 * @mib})
      expect_environments([{"uid-2", 512 * @mib}, {"uid-3", 512 * @mib}, {"uid-1", 256 * @mib}])

      assert Accounts.ensure(@conn, environment("try-1", "uid-1", "ephemeral"), settings, @now) ==
               {:no_room,
                "The server for events has no room for this environment: its account needs " <>
                  "256 MiB, and the accounts of the other environments hold 1024 of 1024 MiB. " <>
                  "The environment waits until another one is removed."}
    end

    test "a production environment's account is made whatever the others hold", c do
      settings = Ehos.NatsSettings.settings(%{store_bytes: 2048 * @mib})
      mock_keys(c.keys)
      expect_recorded("staging", 8 * 256 * @mib)
      expect_pushed(~s({"data":{"code":200}}))

      assert Accounts.ensure(@conn, environment("staging", "uid-1", "production"), settings, @now) ==
               :ok
    end

    test "says NATS's refusal, and that it is not connected", c do
      mock_keys(c.keys)
      expect_recorded("staging", 8 * 256 * @mib)
      expect_pushed(~s({"error":{"code":500,"description":"jwt validation failed"}}))

      production = environment("staging", "uid-1", "production")

      assert Accounts.ensure(@conn, production, c.settings, @now) ==
               {:error, "NATS refused the account: jwt validation failed"}

      mock_keys(c.keys)
      expect_recorded("staging", 8 * 256 * @mib)

      expect(ConnectorMock, :request, fn Ehos.Operator.Nats.Connection, _subject, _jwt, 5_000 ->
        {:error, :not_connected}
      end)

      assert Accounts.ensure(@conn, production, c.settings, @now) ==
               {:error, "the operator is not connected to NATS"}
    end
  end

  describe "removing an environment's account" do
    test "is done at once for one the server does not hold", c do
      mock_keys(c.keys)
      expect_lookup(c.keys, "uid-1", "")

      assert Accounts.remove(@conn, @namespace, "uid-1", c.settings, @now) == :ok
    end

    test "deletes its streams as a user of the account, then the account", c do
      account = Keys.account(c.keys, "uid-1")
      mock_keys(c.keys)
      mock_ca()
      expect_lookup(c.keys, "uid-1", "eyJ0eXAi.account.jwt")
      connection = expect_connect(account)

      expect(ConnectorMock, :request, 3, fn
        ^connection, "$JS.API.STREAM.NAMES", "{}", 5_000 ->
          {:ok, ~s({"total":2,"streams":["office","billing"]})}

        ^connection, "$JS.API.STREAM.DELETE." <> stream, "", 5_000 ->
          send(self(), {:deleted, stream})
          {:ok, ~s({"success":true})}
      end)

      expect(ConnectorMock, :close, fn ^connection -> :ok end)

      expect(ConnectorMock, :request, fn Ehos.Operator.Nats.Connection,
                                         "$SYS.REQ.CLAIMS.DELETE",
                                         request,
                                         5_000 ->
        send(self(), {:deletion, request})
        {:ok, ~s({"data":{"code":200,"message":"deleted 1 accounts"}})}
      end)

      assert Accounts.remove(@conn, @namespace, "uid-1", c.settings, @now) == :ok
      assert_received {:deleted, "office"}
      assert_received {:deleted, "billing"}
      assert_received {:deletion, request}
      assert {:ok, %{"nats" => %{"accounts" => [public]}}} = NatsJwt.verify(request)
      assert public == Nkey.public_key(account)
    end

    test "a stream NATS does not delete leaves the account, and closes its connection", c do
      account = Keys.account(c.keys, "uid-1")
      mock_keys(c.keys)
      mock_ca()
      expect_lookup(c.keys, "uid-1", "eyJ0eXAi.account.jwt")
      connection = expect_connect(account)

      expect(ConnectorMock, :request, 2, fn
        ^connection, "$JS.API.STREAM.NAMES", "{}", 5_000 ->
          {:ok, ~s({"total":1,"streams":["office"]})}

        ^connection, "$JS.API.STREAM.DELETE.office", "", 5_000 ->
          {:ok, ~s({"error":{"code":500,"description":"stream is busy"}})}
      end)

      expect(ConnectorMock, :close, fn ^connection -> :ok end)

      assert Accounts.remove(@conn, @namespace, "uid-1", c.settings, @now) ==
               {:error, "NATS did not delete the stream office: stream is busy"}
    end
  end

  defp environment(name, uid, type),
    do: %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosEnvironment",
      "metadata" => %{"name" => name, "namespace" => @namespace, "uid" => uid},
      "spec" => %{"type" => type}
    }

  defp expect_environments(storages) do
    expect(KubeMock, :list_namespace, fn @conn,
                                         "ehos.empowered.house/v1alpha1",
                                         "EhosEnvironment",
                                         @namespace ->
      {:ok,
       for {uid, storage} <- storages do
         status = if storage, do: %{"eventsAccountBytes" => storage}, else: %{}
         %{"metadata" => %{"uid" => uid}, "status" => status}
       end}
    end)
  end

  defp mock_keys(keys) do
    expect(KubeMock, :get, fn @conn, "v1", "Secret", @namespace, "ehos-nats-keys" ->
      {:ok, Keys.secret(keys, @namespace)}
    end)
  end

  defp mock_ca do
    %{cert: der} = :public_key.pkix_test_root_cert(~c"EHOS test CA", [])
    pem = :public_key.pem_encode([{:Certificate, der, :not_encrypted}])

    expect(KubeMock, :get, fn @conn, "v1", "ConfigMap", @namespace, "ehos-nats-ca" ->
      {:ok, %{"data" => %{"ca.crt" => pem}}}
    end)
  end

  defp expect_recorded(name, storage) do
    expect(KubeMock, :apply_status_as, fn @conn, object, "ehos-operator-accounts" ->
      assert object == %{
               "apiVersion" => "ehos.empowered.house/v1alpha1",
               "kind" => "EhosEnvironment",
               "metadata" => %{"name" => name, "namespace" => @namespace},
               "status" => %{"eventsAccountBytes" => storage}
             }

      :ok
    end)
  end

  defp expect_pushed(reply) do
    expect(ConnectorMock, :request, fn Ehos.Operator.Nats.Connection,
                                       "$SYS.REQ.CLAIMS.UPDATE",
                                       jwt,
                                       5_000 ->
      send(self(), {:pushed, jwt})
      {:ok, reply}
    end)
  end

  defp expect_lookup(keys, uid, reply) do
    subject = "$SYS.REQ.ACCOUNT.#{Nkey.public_key(Keys.account(keys, uid))}.CLAIMS.LOOKUP"

    expect(ConnectorMock, :request, fn Ehos.Operator.Nats.Connection, ^subject, "", 5_000 ->
      {:ok, reply}
    end)
  end

  defp expect_connect(account) do
    connection = spawn(fn -> Process.sleep(:infinity) end)

    expect(ConnectorMock, :connect, fn settings ->
      assert {:ok, claims} = NatsJwt.verify(settings.jwt)
      assert claims["iss"] == Nkey.public_key(account)
      assert Nkey.kind(settings.nkey_seed.()) == {:ok, :user}
      {:ok, connection}
    end)

    connection
  end
end
