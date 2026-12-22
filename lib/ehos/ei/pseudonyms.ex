defmodule Ehos.Ei.Pseudonyms do
  @moduledoc """
  The pseudonyms the `ei` role gives a recipient in place of an identifier: the same identifier
  is the same pseudonym for one recipient and one generation, on every page and every replica, and
  another for any other recipient or generation. A recipient keeps them for years, so the form
  below is fixed; changing it would give every recipient a new generation.

  A pseudonym is `p<generation>_` and the first 128 bits of HMAC-SHA256(k, `[domain, id]`) in
  base64url without padding, 22 characters. `[domain, id]` is a JSON array, encoded compactly by
  `Jason`; an integer id and the string of its digits are different ids. k is the recipient's key
  of that generation: HKDF-SHA256 (RFC 5869) of the installation's pseudonym key, with the salt
  `ehos-ei-pseudonym` and the info the recipient's id, 36 lowercase characters, followed by the
  generation in decimal digits, 32 bytes long. Which domain an identifier takes is the caller's.

  The governance plane keeps the pseudonym key's fingerprint (`fingerprint/1`), never the key, so
  it can refuse every read when a replica holds another key.

  Pure: no process, no file, no clock.
  """

  @salt "ehos-ei-pseudonym"
  @fingerprint "ehos-ei-pseudonym-key-fingerprint"
  @key_bytes 32
  @pseudonym_bits 128

  @doc """
  The key of `recipient_id`'s pseudonyms in `generation`, derived from the installation's
  pseudonym key `master`.
  """
  @spec key(binary(), String.t(), pos_integer()) :: binary()
  def key(master, recipient_id, generation)
      when is_binary(master) and is_binary(recipient_id) and is_integer(generation) and
             generation >= 1 do
    hkdf(master, @salt, recipient_id <> Integer.to_string(generation), @key_bytes)
  end

  @doc """
  The pseudonym of `id` in `domain`, under `key` (`key/3`) of `generation`.

      iex> key = Ehos.Ei.Pseudonyms.key(String.duplicate("k", 32), "0f8e6c1a-5b7d-4e2f-9a31-6c2d8e4b7f10", 1)
      iex> Ehos.Ei.Pseudonyms.pseudonym(key, 1, "production/planning/untyped:id", 42)
      "p1_w7nhr-Ykzmj8wNDCWWbsyA"
  """
  @spec pseudonym(binary(), pos_integer(), String.t(), String.t() | integer()) :: String.t()
  def pseudonym(key, generation, domain, id)
      when is_binary(key) and is_integer(generation) and generation >= 1 and is_binary(domain) and
             (is_binary(id) or is_integer(id)) do
    <<head::bitstring-size(@pseudonym_bits), _rest::binary>> =
      :crypto.mac(:hmac, :sha256, key, Jason.encode!([domain, id]))

    "p#{generation}_" <> Base.url_encode64(head, padding: false)
  end

  @doc """
  The fingerprint of the pseudonym key `master`, 64 lowercase hexadecimal characters: the
  HMAC-SHA256 of `ehos-ei-pseudonym-key-fingerprint` under it. It names the key and gives none of
  it away.
  """
  @spec fingerprint(binary()) :: String.t()
  def fingerprint(master) when is_binary(master),
    do: :hmac |> :crypto.mac(:sha256, master, @fingerprint) |> Base.encode16(case: :lower)

  @doc """
  HKDF-SHA256 (RFC 5869): `length` bytes, at most 8160, from the input key `ikm`, `salt` and `info`.
  `:crypto` has HMAC but no HKDF, and no library the project depends on has one; the RFC's own
  test vectors hold it (`Ehos.Ei.PseudonymsTest`).
  """
  @spec hkdf(binary(), binary(), binary(), 1..8160) :: binary()
  def hkdf(ikm, salt, info, length) when is_integer(length) and length in 1..8160 do
    prk = :crypto.mac(:hmac, :sha256, salt, ikm)

    {okm, _previous} =
      Enum.reduce(1..div(length + 31, 32), {<<>>, <<>>}, fn block, {okm, previous} ->
        next = :crypto.mac(:hmac, :sha256, prk, previous <> info <> <<block>>)
        {okm <> next, next}
      end)

    binary_part(okm, 0, length)
  end
end
