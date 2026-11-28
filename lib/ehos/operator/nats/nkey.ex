defmodule Ehos.Operator.Nats.Nkey do
  @moduledoc """
  NATS's keys, as the operator makes and uses them (D-206): an Ed25519 key of one kind, an
  operator, an account or a user, held as its seed, the `S…` string NATS writes, and named by its
  public key, the `O…`, `A…` or `U…` string a JWT carries.

  The `nkeys` library reads a seed, names its public key and signs with it. It makes a new key
  without a seed to keep, so the seed of a new key is written here, in NATS's encoding: two bytes
  of the seed's prefix and the key's kind, the 32 bytes of the key, and a CRC-16, in base32.
  """

  import Bitwise

  @type kind :: :operator | :account | :user

  # NATS's prefixes, one byte before base32: a seed's, and each kind's.
  @seed 18 <<< 3
  @kinds %{operator: 14 <<< 3, account: 0, user: 20 <<< 3}

  @doc "A new key of `kind`, as its seed."
  @spec new(kind()) :: String.t()
  def new(kind) when is_map_key(@kinds, kind) do
    prefix = Map.fetch!(@kinds, kind)
    raw = <<@seed ||| prefix >>> 5, (prefix &&& 31) <<< 3>> <> :crypto.strong_rand_bytes(32)
    Base.encode32(raw <> <<crc16(raw)::little-16>>, padding: false)
  end

  @doc """
  The kind of key `seed` is, or `:error` when it is not a seed of a kind the operator uses or its
  checksum does not hold.
  """
  @spec kind(String.t()) :: {:ok, kind()} | :error
  def kind(seed) when is_binary(seed) do
    with {:ok, decoded} <- Base.decode32(seed, padding: false),
         <<first, second, _key::binary-32, crc::little-16>> <- decoded,
         true <- crc == crc16(binary_part(decoded, 0, 34)),
         true <- (first &&& 0xF8) == @seed,
         prefix = (first &&& 7) <<< 5 ||| second >>> 3,
         {kind, _prefix} <- Enum.find(@kinds, fn {_kind, p} -> p == prefix end) do
      {:ok, kind}
    else
      _ -> :error
    end
  end

  def kind(_seed), do: :error

  @doc "The public key of `seed`: what a JWT names it by."
  @spec public_key(String.t()) :: String.t()
  def public_key(seed), do: seed |> keypair() |> NKEYS.Keypair.public_key()

  @doc "`message` signed with `seed`, the 64 bytes of an Ed25519 signature."
  @spec sign(String.t(), binary()) :: binary()
  def sign(seed, message), do: seed |> keypair() |> NKEYS.Keypair.sign(message)

  @doc """
  Whether `signature` is `public_key`'s over `message`. A public key that is not one is `false`.
  """
  @spec verify?(String.t(), binary(), binary()) :: boolean()
  def verify?(public_key, message, signature) do
    case raw_public_key(public_key) do
      {:ok, raw} -> :crypto.verify(:eddsa, :none, message, signature, [raw, :ed25519])
      :error -> false
    end
  end

  # nkeys' own reading of a public key checks its CRC without its first byte, which holds only for
  # an account's, whose first byte is zero.
  defp raw_public_key(public_key) do
    with {:ok, decoded} <- Base.decode32(public_key, padding: false),
         <<prefix, raw::binary-32, crc::little-16>> <- decoded,
         true <- crc == crc16(<<prefix>> <> raw),
         true <- prefix in Map.values(@kinds) do
      {:ok, raw}
    else
      _ -> :error
    end
  end

  defp keypair(seed) do
    {:ok, keypair} = NKEYS.Keypair.from_seed(seed)
    keypair
  end

  # CRC-16/XMODEM, as NATS checks an encoded key.
  defp crc16(bytes) do
    for <<byte <- bytes>>, reduce: 0 do
      crc ->
        Enum.reduce(0..7, bxor(crc, byte <<< 8), fn _, crc ->
          if (crc &&& 0x8000) != 0,
            do: bxor(crc <<< 1, 0x1021) &&& 0xFFFF,
            else: crc <<< 1 &&& 0xFFFF
        end)
    end
  end
end
