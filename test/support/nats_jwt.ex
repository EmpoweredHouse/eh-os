defmodule Ehos.NatsJwt do
  @moduledoc """
  Reads back, in tests, a JWT that `Ehos.Operator.Nats.Jwt` wrote (D-206): its claims once its
  signature holds for the issuer it names. NATS checks them in the cluster; the operator itself
  never reads one.
  """

  import Bitwise

  @header Base.url_encode64(~s({"typ":"JWT","alg":"ed25519-nkey"}), padding: false)

  @doc "The claims of `token`, or `:error` when it is not such a JWT or its signature fails."
  @spec verify(String.t()) :: {:ok, map()} | :error
  def verify(token) do
    with [@header, payload, signature] <- String.split(token, "."),
         {:ok, json} <- Base.url_decode64(payload, padding: false),
         {:ok, %{"iss" => issuer} = claims} <- Jason.decode(json),
         {:ok, signature} <- Base.url_decode64(signature, padding: false),
         {:ok, key} <- public_key(issuer),
         true <-
           :crypto.verify(:eddsa, :none, @header <> "." <> payload, signature, [key, :ed25519]) do
      {:ok, claims}
    else
      _ -> :error
    end
  end

  # An operator's, an account's or a user's public key: its kind's byte, the key, a CRC-16.
  defp public_key(encoded) do
    with {:ok, <<prefix, key::binary-32, crc::little-16>>} <-
           Base.decode32(encoded, padding: false),
         true <- prefix in [14 <<< 3, 0, 20 <<< 3],
         true <- crc == crc16(<<prefix>> <> key) do
      {:ok, key}
    else
      _ -> :error
    end
  end

  defp crc16(bytes) do
    for <<byte <- bytes>>, reduce: 0 do
      crc -> Enum.reduce(0..7, bxor(crc, byte <<< 8), fn _bit, crc -> crc_step(crc) end)
    end
  end

  defp crc_step(crc) when (crc &&& 0x8000) != 0, do: bxor(crc <<< 1, 0x1021) &&& 0xFFFF
  defp crc_step(crc), do: crc <<< 1 &&& 0xFFFF
end
