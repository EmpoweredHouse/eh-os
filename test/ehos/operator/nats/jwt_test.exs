defmodule Ehos.Operator.Nats.JwtTest do
  # D-206: the JWTs NATS accepts in operator mode, each signed by the key that issues it. That the
  # server accepts them is CI's Cluster job's (test/cluster/nats_test.exs).
  use ExUnit.Case, async: true

  alias Ehos.NatsJwt
  alias Ehos.Operator.Nats.{Jwt, Nkey}

  @now ~U[2026-11-28 12:00:00Z]

  test "the operator's JWT is self-signed and names its signing keys and the system account" do
    operator = Nkey.new(:operator)
    signing = Nkey.public_key(Nkey.new(:operator))
    system = Nkey.public_key(Nkey.new(:account))

    token =
      Jwt.operator(operator,
        name: "ehos",
        issued_at: @now,
        signing_keys: [signing],
        system_account: system
      )

    assert {:ok, claims} = NatsJwt.verify(token)
    assert claims["iss"] == Nkey.public_key(operator)
    assert claims["sub"] == Nkey.public_key(operator)
    assert claims["iat"] == DateTime.to_unix(@now)
    assert claims["name"] == "ehos"

    assert claims["nats"] == %{
             "type" => "operator",
             "version" => 2,
             "signing_keys" => [signing],
             "system_account" => system
           }
  end

  test "an account's JWT is signed by the signing key, with every limit of NATS's own stated" do
    signing = Nkey.new(:operator)
    account = Nkey.public_key(Nkey.new(:account))

    assert {:ok, claims} =
             NatsJwt.verify(Jwt.account(signing, account, name: "SYS", issued_at: @now))

    assert claims["iss"] == Nkey.public_key(signing)
    assert claims["sub"] == account

    assert claims["nats"] == %{
             "type" => "account",
             "version" => 2,
             "limits" => %{
               "subs" => -1,
               "data" => -1,
               "payload" => -1,
               "imports" => -1,
               "exports" => -1,
               "wildcards" => true,
               "conn" => -1,
               "leaf" => -1
             }
           }
  end

  # D-206: an environment's account, with JetStream's limits, every stream stating its size.
  test "an environment's account states JetStream's limits, and keeps nothing in memory" do
    signing = Nkey.new(:operator)
    account = Nkey.public_key(Nkey.new(:account))

    limits = %{storage: 2_147_483_648, streams: 8, consumers: 64, stream_max_bytes: 268_435_456}

    assert {:ok, claims} =
             NatsJwt.verify(
               Jwt.account(signing, account, name: "staging", issued_at: @now, jetstream: limits)
             )

    assert claims["nats"]["limits"] == %{
             "subs" => -1,
             "data" => -1,
             "payload" => -1,
             "imports" => -1,
             "exports" => -1,
             "wildcards" => true,
             "conn" => -1,
             "leaf" => -1,
             "mem_storage" => 0,
             "disk_storage" => 2_147_483_648,
             "streams" => 8,
             "consumer" => 64,
             "mem_max_stream_bytes" => 0,
             "disk_max_stream_bytes" => 268_435_456,
             "max_bytes_required" => true,
             "max_ack_pending" => -1
           }
  end

  test "the request that removes accounts is about the signing key itself, signed by it" do
    signing = Nkey.new(:operator)
    accounts = [Nkey.public_key(Nkey.new(:account))]

    assert {:ok, claims} = NatsJwt.verify(Jwt.deletion(signing, accounts, @now))
    assert claims["iss"] == Nkey.public_key(signing)
    assert claims["sub"] == Nkey.public_key(signing)
    assert claims["nats"] == %{"type" => "generic", "version" => 2, "accounts" => accounts}
  end

  test "a user's JWT is signed by its account's key" do
    account = Nkey.new(:account)
    user = Nkey.public_key(Nkey.new(:user))

    assert {:ok, claims} =
             NatsJwt.verify(Jwt.user(account, user, name: "ehos-operator", issued_at: @now))

    assert claims["iss"] == Nkey.public_key(account)
    assert claims["sub"] == user
    refute Map.has_key?(claims, "exp")

    assert claims["nats"] == %{
             "type" => "user",
             "version" => 2,
             "pub" => %{},
             "sub" => %{},
             "subs" => -1,
             "data" => -1,
             "payload" => -1
           }
  end

  # #1957's review: NATS restricts a direction only when it names a subject.
  test "a user given no subject in a direction may use none there, and one given none is unlimited" do
    account = Nkey.new(:account)
    user = Nkey.public_key(Nkey.new(:user))

    jwt =
      Jwt.user(account, user, name: "u", issued_at: @now, publish: [], subscribe: ["_INBOX.a.>"])

    assert {:ok, %{"nats" => nats}} = NatsJwt.verify(jwt)

    assert Map.take(nats, ["pub", "sub"]) == %{
             "pub" => %{"deny" => [">"]},
             "sub" => %{"allow" => ["_INBOX.a.>"]}
           }

    assert {:ok, %{"nats" => open}} =
             NatsJwt.verify(Jwt.user(account, user, name: "u", issued_at: @now))

    assert Map.take(open, ["pub", "sub"]) == %{"pub" => %{}, "sub" => %{}}
  end

  test "its jti is the hash of the claims without it, as NATS's library writes it" do
    token =
      Jwt.user(Nkey.new(:account), Nkey.public_key(Nkey.new(:user)), name: "u", issued_at: @now)

    {:ok, claims} = NatsJwt.verify(token)
    {jti, rest} = Map.pop(claims, "jti")

    assert jti == :crypto.hash(:sha512_256, Jason.encode!(rest)) |> Base.encode32(padding: false)
  end

  test "a JWT whose claims were changed, or that is not one, is refused" do
    token =
      Jwt.user(Nkey.new(:account), Nkey.public_key(Nkey.new(:user)), name: "u", issued_at: @now)

    [header, payload, signature] = String.split(token, ".")

    forged =
      payload
      |> Base.url_decode64!(padding: false)
      |> Jason.decode!()
      |> Map.put("name", "someone else")
      |> Jason.encode!()
      |> Base.url_encode64(padding: false)

    assert NatsJwt.verify(Enum.join([header, forged, signature], ".")) == :error
    assert NatsJwt.verify("a.b.c") == :error
    assert NatsJwt.verify("token") == :error
  end
end
