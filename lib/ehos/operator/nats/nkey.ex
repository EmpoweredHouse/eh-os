defmodule Ehos.Operator.Nats.Nkey do
  @moduledoc """
  NATS's keys, as the operator makes and uses them (D-206): an Ed25519 key of one kind, an
  operator, an account or a user, held as its seed, the `S…` string NATS writes, and named by its
  public key, the `O…`, `A…` or `U…` string a JWT carries.

  Each is NATS's encoding of the key's 32 bytes: one or two bytes naming the kind, the key, and a
  CRC-16, in base32 without padding. The keys are made, and sign, with OTP's `:crypto`.
  """

  import Bitwise

  @type kind :: :operator | :account | :user

  # NATS's prefixes, one byte before base32: a seed's, and each kind's.
  @seed 18 <<< 3
  @kinds %{operator: 14 <<< 3, account: 0, user: 20 <<< 3}

  @doc "A new key of `kind`, as its seed."
  @spec new(kind()) :: String.t()
  def new(kind) when is_map_key(@kinds, kind), do: from_raw(kind, :crypto.strong_rand_bytes(32))

  @doc "The key of `kind` whose Ed25519 seed is the 32 bytes `raw`, as its seed."
  @spec from_raw(kind(), <<_::256>>) :: String.t()
  def from_raw(kind, <<raw::binary-32>>) when is_map_key(@kinds, kind) do
    prefix = Map.fetch!(@kinds, kind)
    encode(<<@seed ||| prefix >>> 5, (prefix &&& 31) <<< 3>> <> raw)
  end

  @doc "The 32 bytes of `seed`'s Ed25519 seed."
  @spec raw(String.t()) :: <<_::256>>
  def raw(seed) do
    {:ok, _kind, raw} = decode_seed(seed)
    raw
  end

  @doc """
  The kind of key `seed` is, or `:error` when it is not a seed of a kind the operator uses or its
  checksum does not hold.
  """
  @spec kind(String.t()) :: {:ok, kind()} | :error
  def kind(seed) do
    case decode_seed(seed) do
      {:ok, kind, _raw} -> {:ok, kind}
      :error -> :error
    end
  end

  @doc "The public key of `seed`: what a JWT names it by."
  @spec public_key(String.t()) :: String.t()
  def public_key(seed) do
    {:ok, kind, raw} = decode_seed(seed)
    {public, _private} = :crypto.generate_key(:eddsa, :ed25519, raw)
    encode(<<Map.fetch!(@kinds, kind)>> <> public)
  end

  @doc "`message` signed with `seed`, the 64 bytes of an Ed25519 signature."
  @spec sign(String.t(), binary()) :: binary()
  def sign(seed, message) do
    {:ok, _kind, raw} = decode_seed(seed)
    :crypto.sign(:eddsa, :none, message, [raw, :ed25519])
  end

  defp decode_seed(seed) when is_binary(seed) do
    with {:ok, decoded} <- Base.decode32(seed, padding: false),
         <<first, second, raw::binary-32, crc::little-16>> <- decoded,
         true <- crc == crc16(binary_part(decoded, 0, 34)),
         true <- (first &&& 0xF8) == @seed,
         prefix = (first &&& 7) <<< 5 ||| second >>> 3,
         {kind, _prefix} <- Enum.find(@kinds, fn {_kind, p} -> p == prefix end) do
      {:ok, kind, raw}
    else
      _ -> :error
    end
  end

  defp decode_seed(_seed), do: :error

  defp encode(bytes), do: Base.encode32(bytes <> <<crc16(bytes)::little-16>>, padding: false)

  # CRC-16/XMODEM, as NATS checks an encoded key.
  defp crc16(bytes) do
    for <<byte <- bytes>>, reduce: 0 do
      crc -> Enum.reduce(0..7, bxor(crc, byte <<< 8), fn _bit, crc -> crc_step(crc) end)
    end
  end

  defp crc_step(crc) when (crc &&& 0x8000) != 0, do: bxor(crc <<< 1, 0x1021) &&& 0xFFFF
  defp crc_step(crc), do: crc <<< 1 &&& 0xFFFF
end
