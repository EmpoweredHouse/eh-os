defmodule Ehos.Operator.Nats.AccountsTest do
  # D-206 (#1949): an environment's NATS account, made with its type's limits, within the server's
  # store, pushed only when the server lacks it, and removed with its streams. That the server takes
  # them is CI's Cluster job's (test/cluster/nats_accounts_test.exs).
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.NatsJwt
  alias Ehos.Operator.KubeMock
  alias Ehos.Operator.Nats.{Accounts, ConnectorMock, Jwt, Keys, Nkey}

  @moduletag evidence: "D-206"

  @namespace "ehos-system"
  @conn %K8s.Conn{}
  @now ~U[2026-11-28 12:00:00Z]
  @gib 1_073_741_824
  # D-216: two streams more, which park what a subscriber did not take, in a stream's room and 4 MiB.
  @parking @gib + 4 * 1_048_576
  @production %{storage: 4 * @gib + @parking, streams: 6, consumers: 64, stream_max_bytes: @gib}
  @ephemeral %{storage: @gib + @parking, streams: 3, consumers: 16, stream_max_bytes: @gib}
  @store_mib div(@production.storage + @ephemeral.storage, 1_048_576)

  setup :verify_on_exit!

  setup do
    %{keys: Keys.new(), settings: Ehos.NatsSettings.settings()}
  end

  describe "making an environment's account" do
    test "records its storage, then pushes it, signed, with its type's limits", c do
      production = environment("staging", "uid-1", "production")
      mock_keys(c.keys)
      expect_environments([])
      expect_recorded(production, @production.storage)
      expect_fresh(production)
      expect_lookup(c.keys, "uid-1", "")
      expect_pushed(~s({"data":{"code":200,"message":"jwt updated"}}))

      assert Accounts.ensure(@conn, production, c.settings, @now) == :ok

      assert_received {:pushed, jwt}
      assert {:ok, claims} = NatsJwt.verify(jwt)
      assert claims["iss"] == Nkey.public_key(c.keys.signing)
      assert claims["sub"] == Nkey.public_key(Keys.account(c.keys, "uid-1"))
      assert claims["name"] == "staging"
      assert claims["nats"]["limits"] == Jwt.account_limits(@production)
    end

    test "pushes nothing, and records nothing, for an account the server holds as it is", c do
      mock_keys(c.keys)
      expect_lookup(c.keys, "uid-1", held_jwt(c.keys, "uid-1", @production))

      assert ensure(c, recorded("staging", "uid-1", "production", @production.storage)) == :ok
    end

    # D-206, when the volume is lost: the server's resolver lacks it, and it is pushed again.
    test "pushes again an account the server no longer holds, or holds with other limits", c do
      for held <- ["", held_jwt(c.keys, "uid-1", %{@production | consumers: 8})] do
        mock_keys(c.keys)
        expect_lookup(c.keys, "uid-1", held)
        expect_pushed(~s({"data":{"code":200}}))

        assert ensure(c, recorded("staging", "uid-1", "production", @production.storage)) == :ok
      end
    end

    test "makes an ephemeral environment's account that fits beside the others", c do
      ephemeral = environment("try-1", "uid-1", "ephemeral")
      mock_keys(c.keys)

      expect_environments([
        {"uid-2", @production.storage},
        {"uid-3", @ephemeral.storage},
        {"uid-4", nil}
      ])

      expect_recorded(ephemeral, @ephemeral.storage)
      expect_fresh(ephemeral)
      expect_lookup(c.keys, "uid-1", "")
      expect_pushed(~s({"data":{"code":200}}))

      settings =
        Ehos.NatsSettings.settings(%{store_bytes: @production.storage + 3 * @ephemeral.storage})

      assert Accounts.ensure(@conn, ephemeral, settings, @now) == :ok
    end

    test "makes no account that does not fit, of either type, and pushes nothing", c do
      settings =
        Ehos.NatsSettings.settings(%{store_bytes: @production.storage + @ephemeral.storage})

      for {type, limits} <- [{"ephemeral", @ephemeral}, {"production", @production}] do
        mock_keys(c.keys)

        expect_environments([
          {"uid-2", @production.storage},
          {"uid-3", @ephemeral.storage},
          {"uid-1", @ephemeral.storage}
        ])

        assert Accounts.ensure(@conn, environment("try-1", "uid-1", type), settings, @now) ==
                 {:no_room,
                  "The server for events has no room for this environment's account: it needs " <>
                    "#{div(limits.storage, 1_048_576)} MiB, and the accounts of the other environments hold " <>
                    "#{@store_mib} of #{@store_mib} MiB. It is made once another environment is removed."}
      end
    end

    test "does not ask again whether an account it recorded fits, when others filled the store",
         c do
      mock_keys(c.keys)
      expect_lookup(c.keys, "uid-1", held_jwt(c.keys, "uid-1", @ephemeral))
      settings = Ehos.NatsSettings.settings(%{store_bytes: @ephemeral.storage})
      environment = recorded("try-1", "uid-1", "ephemeral", @ephemeral.storage)
      expect_fresh(environment)

      assert Accounts.ensure(@conn, environment, settings, @now) == :ok
    end

    # A smaller account recorded before NATS held it would let another environment past the store.
    test "keeps a smaller account's larger storage counted until NATS holds the smaller one", c do
      shrunk = recorded("staging", "uid-1", "production", 8 * @gib)

      mock_keys(c.keys)

      expect_lookup(
        c.keys,
        "uid-1",
        held_jwt(c.keys, "uid-1", %{@production | storage: 8 * @gib, streams: 8})
      )

      expect(ConnectorMock, :request, fn _connection, "$SYS.REQ.CLAIMS.UPDATE", _jwt, 5_000 ->
        {:error, :timeout}
      end)

      assert ensure(c, shrunk) == {:error, "NATS did not answer within 5 seconds"}

      mock_keys(c.keys)

      expect_lookup(
        c.keys,
        "uid-1",
        held_jwt(c.keys, "uid-1", %{@production | storage: 8 * @gib, streams: 8})
      )

      expect_pushed(~s({"data":{"code":200}}))
      expect_recorded(shrunk, @production.storage)

      assert ensure(c, shrunk) == :ok
    end

    test "two environments made at once never both take the last room", c do
      settings = Ehos.NatsSettings.settings(%{store_bytes: @ephemeral.storage})
      test = self()
      {:ok, store} = Agent.start_link(fn -> [] end)

      stub(KubeMock, :get, fn
        @conn, "v1", "Secret", @namespace, "ehos-nats-keys" ->
          {:ok, Keys.secret(c.keys, @namespace)}

        @conn, _api, "EhosEnvironment", @namespace, _name ->
          {:error, :not_found}
      end)

      stub(KubeMock, :list_namespace, fn @conn, _api, "EhosEnvironment", @namespace ->
        {:ok, Agent.get(store, & &1)}
      end)

      stub(KubeMock, :apply_status_as, fn @conn, object, "ehos-operator-accounts" ->
        # Slow enough that, without the lock, the other would list before this one is recorded.
        Process.sleep(50)
        Agent.update(store, &[object | &1])
        :ok
      end)

      stub(ConnectorMock, :request, fn _connection, subject, _body, 5_000 ->
        if String.ends_with?(subject, "CLAIMS.LOOKUP"),
          do: {:ok, ""},
          else: {:ok, ~s({"data":{}})}
      end)

      results =
        for uid <- ["uid-1", "uid-2"] do
          Task.async(fn ->
            allow(KubeMock, test, self())
            allow(ConnectorMock, test, self())
            Accounts.ensure(@conn, environment("try-#{uid}", uid, "ephemeral"), settings, @now)
          end)
        end
        |> Task.await_many()
        |> Enum.map(fn
          :ok -> :ok
          {:no_room, _message} -> :no_room
        end)

      assert Enum.sort(results) == [:no_room, :ok]
    end

    test "says NATS's refusal", c do
      mock_keys(c.keys)
      expect_lookup(c.keys, "uid-1", "")
      expect_pushed(~s({"error":{"code":500,"description":"jwt validation failed"}}))

      assert ensure(c, recorded("staging", "uid-1", "production", @production.storage)) ==
               {:error, "NATS refused the account: jwt validation failed"}
    end

    test "says that the operator is not connected to NATS", c do
      mock_keys(c.keys)

      expect(ConnectorMock, :request, fn Ehos.Operator.Nats.Connection, _lookup, "", 5_000 ->
        {:error, :not_connected}
      end)

      assert ensure(c, recorded("staging", "uid-1", "production", @production.storage)) ==
               {:error, "the operator is not connected to NATS"}
    end
  end

  # #1969: a bus proxy's user whose rights narrow is revoked, kept in the environment's status so a
  # lost volume loses no revocation, and carried by the account's JWT.
  describe "revoking a bus proxy's user" do
    @day 24 * 3600

    test "records it, then pushes the account again with it and the limits the server holds", c do
      kept = %{"user" => "UKEPT", "at" => DateTime.to_unix(@now) - 10 * @day}
      expired = %{"user" => "UOLD", "at" => DateTime.to_unix(@now) - 31 * @day}

      environment =
        recorded("staging", "uid-1", "production", @production.storage)
        |> put_in(["status", "eventsRevokedUsers"], [expired, kept])

      expect_fresh(environment)
      expect_revoked(environment, [kept, %{"user" => "UNEW", "at" => DateTime.to_unix(@now)}])
      mock_keys(c.keys)
      held = held_jwt(c.keys, "uid-1", %{@production | consumers: 8})
      expect_lookup(c.keys, "uid-1", held)
      expect_pushed(~s({"data":{"code":200}}))

      assert Accounts.revoke(@conn, environment, {"UNEW", 0}, @now) == :ok

      assert_received {:pushed, jwt}
      assert {:ok, claims} = NatsJwt.verify(jwt)
      assert claims["sub"] == Nkey.public_key(Keys.account(c.keys, "uid-1"))
      assert claims["nats"]["limits"] == Jwt.account_limits(%{@production | consumers: 8})

      assert claims["nats"]["revocations"] == %{
               "UKEPT" => kept["at"],
               "UNEW" => DateTime.to_unix(@now)
             }

      # NATS keeps the newer of two JWTs: this one is a second after the one it holds.
      assert claims["iat"] == DateTime.to_unix(@now) + 1
    end

    # A clock that stepped back would otherwise revoke before the user's issue, which NATS ignores.
    test "revokes a user no earlier than it was issued", c do
      environment = recorded("staging", "uid-1", "production", @production.storage)
      later = DateTime.to_unix(@now) + 60
      expect_fresh(environment)
      expect_revoked(environment, [%{"user" => "UNEW", "at" => later}])
      mock_keys(c.keys)
      expect_lookup(c.keys, "uid-1", "")

      assert Accounts.revoke(@conn, environment, {"UNEW", later}, @now) == :ok
    end

    test "records it, and pushes nothing, for an account the server does not hold yet", c do
      environment = recorded("staging", "uid-1", "production", @production.storage)
      expect_fresh(environment)
      expect_revoked(environment, [%{"user" => "UNEW", "at" => DateTime.to_unix(@now)}])
      mock_keys(c.keys)
      expect_lookup(c.keys, "uid-1", "")

      assert Accounts.revoke(@conn, environment, {"UNEW", 0}, @now) == :ok
    end

    test "is recorded and tried again when the server holds the account with no limits it can read",
         c do
      environment = recorded("staging", "uid-1", "production", @production.storage)
      expect_fresh(environment)
      expect_revoked(environment, [%{"user" => "UNEW", "at" => DateTime.to_unix(@now)}])
      mock_keys(c.keys)
      expect_lookup(c.keys, "uid-1", "eyJ0eXAi.not-claims.sig")

      assert {:error, "the account's JWT on the server has no limits" <> _rest} =
               Accounts.revoke(@conn, environment, {"UNEW", 0}, @now)
    end

    test "is not done when the API server does not record it, nor read the environment" do
      environment = recorded("staging", "uid-1", "production", @production.storage)
      expect_fresh(environment)

      expect(KubeMock, :apply_status_as, fn @conn, _object, "ehos-operator-revocations" ->
        {:error, :timeout}
      end)

      assert {:error, "cannot record the revocation: " <> _why} =
               Accounts.revoke(@conn, environment, {"UNEW", 0}, @now)

      expect(KubeMock, :get, fn @conn, _api, "EhosEnvironment", @namespace, "staging" ->
        {:error, :timeout}
      end)

      assert {:error, "cannot read the environment: " <> _why} =
               Accounts.revoke(@conn, environment, {"UNEW", 0}, @now)
    end

    test "is done for an environment made again under its name, whose account is another" do
      environment = environment("staging", "uid-1", "production")

      expect(KubeMock, :get, fn @conn, _api, "EhosEnvironment", @namespace, "staging" ->
        {:ok, environment("staging", "uid-2", "production")}
      end)

      assert Accounts.revoke(@conn, environment, {"UNEW", 0}, @now) == :ok
    end

    test "pushes nothing for an account the server holds with its revocations", c do
      at = DateTime.to_unix(@now) - 3600

      environment =
        recorded("staging", "uid-1", "production", @production.storage)
        |> put_in(["status", "eventsRevokedUsers"], [%{"user" => "UOLD", "at" => at}])

      held =
        Jwt.account(c.keys.signing, Nkey.public_key(Keys.account(c.keys, "uid-1")),
          name: "staging",
          issued_at: @now,
          jetstream: @production,
          revocations: %{"UOLD" => at}
        )

      mock_keys(c.keys)
      expect_lookup(c.keys, "uid-1", held)

      assert ensure(c, environment) == :ok
    end

    test "is done for an environment that is gone, whose account goes with it" do
      environment = environment("staging", "uid-1", "production")

      expect(KubeMock, :get, fn @conn, _api, "EhosEnvironment", @namespace, "staging" ->
        {:error, :not_found}
      end)

      assert Accounts.revoke(@conn, environment, {"UNEW", 0}, @now) == :ok
    end

    test "waits once the account revokes as many users as it keeps" do
      at = DateTime.to_unix(@now)

      environment =
        recorded("staging", "uid-1", "production", @production.storage)
        |> put_in(
          ["status", "eventsRevokedUsers"],
          for(n <- 1..1000, do: %{"user" => "U#{n}", "at" => at})
        )

      expect_fresh(environment)

      assert Accounts.revoke(@conn, environment, {"UNEW", 0}, @now) ==
               {:full,
                "the environment's account revokes 1000 users already, the most it keeps; " <>
                  "the oldest expire within 30 days"}
    end

    # D-206, when the volume is lost: the account is pushed again, and its revocations with it.
    test "are pushed again with the account when the server no longer holds them", c do
      revoked = %{"user" => "UNEW", "at" => DateTime.to_unix(@now) - 3600}

      environment =
        recorded("staging", "uid-1", "production", @production.storage)
        |> put_in(["status", "eventsRevokedUsers"], [revoked])

      for held <- ["", held_jwt(c.keys, "uid-1", @production)] do
        mock_keys(c.keys)
        expect_lookup(c.keys, "uid-1", held)
        expect_pushed(~s({"data":{"code":200}}))

        assert ensure(c, environment) == :ok

        assert_received {:pushed, jwt}
        assert {:ok, claims} = NatsJwt.verify(jwt)
        assert claims["nats"]["revocations"] == %{"UNEW" => revoked["at"]}
      end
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

      expect_names(connection, 0, ~s({"total":2,"streams":["office","billing"]}))
      expect_stream_deleted(connection, 2)

      expect(ConnectorMock, :close, fn ^connection -> :ok end)
      expect_deletion()

      assert Accounts.remove(@conn, @namespace, "uid-1", c.settings, @now) == :ok
      assert_received {:deleted, "office"}
      assert_received {:deleted, "billing"}
      assert_received {:deletion, request}
      assert {:ok, %{"nats" => %{"accounts" => [public]}}} = NatsJwt.verify(request)
      assert public == Nkey.public_key(account)
    end

    # The server answers a page of names at a time.
    test "reads every page of the streams' names", c do
      account = Keys.account(c.keys, "uid-1")
      mock_keys(c.keys)
      mock_ca()
      expect_lookup(c.keys, "uid-1", "eyJ0eXAi.account.jwt")
      connection = expect_connect(account)

      expect_names(connection, 0, ~s({"total":2,"streams":["office"]}))
      expect_names(connection, 1, ~s({"total":2,"streams":["billing"]}))
      expect_stream_deleted(connection, 2)
      expect(ConnectorMock, :close, fn ^connection -> :ok end)
      expect_deletion()

      assert Accounts.remove(@conn, @namespace, "uid-1", c.settings, @now) == :ok
      assert_received {:deleted, "office"}
      assert_received {:deleted, "billing"}
    end

    # An account past the server's store has no JetStream, so nothing answers its API.
    test "deletes no stream of an account without JetStream, then the account", c do
      account = Keys.account(c.keys, "uid-1")
      mock_keys(c.keys)
      mock_ca()
      expect_lookup(c.keys, "uid-1", "eyJ0eXAi.account.jwt")
      connection = expect_connect(account)

      expect(ConnectorMock, :request, fn ^connection,
                                         "$JS.API.STREAM.NAMES",
                                         ~s({"offset":0}),
                                         5_000 ->
        {:error, :no_responders}
      end)

      expect(ConnectorMock, :close, fn ^connection -> :ok end)
      expect_deletion()

      assert Accounts.remove(@conn, @namespace, "uid-1", c.settings, @now) == :ok
    end

    test "a stream NATS does not delete leaves the account, and closes its connection", c do
      account = Keys.account(c.keys, "uid-1")
      mock_keys(c.keys)
      mock_ca()
      expect_lookup(c.keys, "uid-1", "eyJ0eXAi.account.jwt")
      connection = expect_connect(account)

      expect(ConnectorMock, :request, 2, fn
        ^connection, "$JS.API.STREAM.NAMES", ~s({"offset":0}), 5_000 ->
          {:ok, ~s({"total":1,"streams":["office"]})}

        ^connection, "$JS.API.STREAM.DELETE.office", "", 5_000 ->
          {:ok, ~s({"error":{"code":500,"description":"stream is busy"}})}
      end)

      expect(ConnectorMock, :close, fn ^connection -> :ok end)

      assert Accounts.remove(@conn, @namespace, "uid-1", c.settings, @now) ==
               {:error, "NATS did not delete the stream office: stream is busy"}
    end

    test "a connection NATS refuses leaves the account, saying so", c do
      mock_keys(c.keys)
      mock_ca()
      expect_lookup(c.keys, "uid-1", "eyJ0eXAi.account.jwt")
      expect(ConnectorMock, :connect, fn _settings -> {:error, "Authorization Violation"} end)

      assert Accounts.remove(@conn, @namespace, "uid-1", c.settings, @now) ==
               {:error, "cannot connect to NATS as the account"}
    end
  end

  defp ensure(c, environment) do
    expect_fresh(environment)
    Accounts.ensure(@conn, environment, c.settings, @now)
  end

  # The environment read again under the lock, as the API server holds it now.
  defp expect_fresh(%{"metadata" => %{"name" => name}} = environment) do
    expect(KubeMock, :get, fn @conn,
                              "ehos.empowered.house/v1alpha1",
                              "EhosEnvironment",
                              @namespace,
                              ^name ->
      {:ok, environment}
    end)
  end

  defp environment(name, uid, type),
    do: %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosEnvironment",
      "metadata" => %{"name" => name, "namespace" => @namespace, "uid" => uid},
      "spec" => %{"type" => type}
    }

  defp recorded(name, uid, type, storage),
    do: Map.put(environment(name, uid, type), "status", %{"eventsAccountBytes" => storage})

  defp held_jwt(keys, uid, limits),
    do:
      Jwt.account(keys.signing, Nkey.public_key(Keys.account(keys, uid)),
        name: "staging",
        issued_at: @now,
        jetstream: limits
      )

  defp expect_revoked(%{"metadata" => metadata}, entries) do
    expect(KubeMock, :apply_status_as, fn @conn, object, "ehos-operator-revocations" ->
      assert object == %{
               "apiVersion" => "ehos.empowered.house/v1alpha1",
               "kind" => "EhosEnvironment",
               "metadata" => Map.take(metadata, ["name", "namespace", "uid"]),
               "status" => %{"eventsRevokedUsers" => entries}
             }

      :ok
    end)
  end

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

  defp expect_recorded(%{"metadata" => metadata}, storage) do
    expect(KubeMock, :apply_status_as, fn @conn, object, "ehos-operator-accounts" ->
      assert object == %{
               "apiVersion" => "ehos.empowered.house/v1alpha1",
               "kind" => "EhosEnvironment",
               "metadata" => Map.take(metadata, ["name", "namespace", "uid"]),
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

  defp expect_names(connection, offset, reply) do
    body = ~s({"offset":#{offset}})

    expect(ConnectorMock, :request, fn ^connection, "$JS.API.STREAM.NAMES", ^body, 5_000 ->
      {:ok, reply}
    end)
  end

  defp expect_stream_deleted(connection, times) do
    expect(ConnectorMock, :request, times, fn ^connection,
                                              "$JS.API.STREAM.DELETE." <> stream,
                                              "",
                                              5_000 ->
      send(self(), {:deleted, stream})
      {:ok, ~s({"success":true})}
    end)
  end

  defp expect_deletion do
    expect(ConnectorMock, :request, fn Ehos.Operator.Nats.Connection,
                                       "$SYS.REQ.CLAIMS.DELETE",
                                       request,
                                       5_000 ->
      send(self(), {:deletion, request})
      {:ok, ~s({"data":{"code":200,"message":"deleted 1 accounts"}})}
    end)
  end

  defp expect_connect(account) do
    connection = spawn(fn -> Process.sleep(:infinity) end)

    expect(ConnectorMock, :connect, fn settings ->
      assert {:ok, claims} = NatsJwt.verify(settings.jwt)
      assert claims["iss"] == Nkey.public_key(account)
      assert claims["exp"] == DateTime.to_unix(DateTime.add(@now, 5, :minute))
      assert settings.no_responders
      assert Nkey.kind(settings.nkey_seed.()) == {:ok, :user}
      {:ok, connection}
    end)

    connection
  end
end
