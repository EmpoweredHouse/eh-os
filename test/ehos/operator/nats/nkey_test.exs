defmodule Ehos.Operator.Nats.NkeyTest do
  # D-206: the seeds the operator makes are NATS's, read back by the nkeys library NATS's Elixir
  # client signs the server's challenge with.
  use ExUnit.Case, async: true

  alias Ehos.Operator.Nats.Nkey

  test "a new key of each kind is a seed NATS reads, named by a public key of that kind" do
    for {kind, letter} <- [operator: "O", account: "A", user: "U"] do
      seed = Nkey.new(kind)

      assert {:ok, %NKEYS.Keypair{} = keypair} = NKEYS.Keypair.from_seed(seed)
      assert "S" <> _ = seed
      assert Nkey.kind(seed) == {:ok, kind}
      assert Nkey.public_key(seed) == NKEYS.Keypair.public_key(keypair)
      assert String.starts_with?(Nkey.public_key(seed), letter)
    end
  end

  test "two new keys differ" do
    refute Nkey.new(:account) == Nkey.new(:account)
  end

  test "it signs as NATS's own library does" do
    seed = Nkey.new(:operator)
    {:ok, keypair} = NKEYS.Keypair.from_seed(seed)

    assert Nkey.sign(seed, "message") == NKEYS.Keypair.sign(keypair, "message")
  end

  test "a seed whose checksum does not hold, a public key and text are no seed" do
    seed = Nkey.new(:operator)
    <<head::binary-10, char, rest::binary>> = seed
    changed = head <> <<if(char == ?A, do: ?B, else: ?A)>> <> rest

    assert Nkey.kind(changed) == :error
    assert Nkey.kind(Nkey.public_key(seed)) == :error
    assert Nkey.kind("seed") == :error
    assert Nkey.kind(nil) == :error
  end
end
