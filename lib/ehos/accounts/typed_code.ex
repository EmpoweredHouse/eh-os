defmodule Ehos.Accounts.TypedCode do
  @moduledoc """
  A random code that a person reads and types, and its hash (D-257): the code of a people manager
  that stands in for a mailbox, and the recovery codes of a second factor. EHOS shows a code once
  and keeps only its hash.

  A code has no letters or digits that read alike (I, L, O, U, 0, 1): 30 symbols, about 4.9 bits
  each. It is shown in groups of a fixed size with dashes between them. A person may type it in
  small letters, and with spaces or dashes anywhere.
  """

  @alphabet ~c"ABCDEFGHJKMNPQRSTVWXYZ23456789"

  @doc "A new random code of `length` symbols, without the dashes."
  @spec random(pos_integer()) :: String.t()
  def random(length), do: random(length, [])

  @doc "`code` in groups of `size` symbols, with a dash between two groups."
  @spec grouped(String.t(), pos_integer()) :: String.t()
  def grouped(code, size) do
    code |> String.graphemes() |> Enum.chunk_every(size) |> Enum.map_join("-", &Enum.join/1)
  end

  @doc "The hash EHOS keeps of `code`, which has no dashes."
  @spec hash(String.t()) :: binary()
  def hash(code), do: :crypto.hash(:sha256, code)

  @doc """
  The hash of a code as a person typed it, which must have `length` symbols: case, spaces and
  dashes do not matter. `:error` for text that cannot be such a code, which is then never looked
  up.
  """
  @spec typed_hash(term(), pos_integer()) :: {:ok, binary()} | :error
  def typed_hash(typed, length) when is_binary(typed) and byte_size(typed) <= 64 do
    # Bytes, not characters: text that is not UTF-8 is refused like any other, never raised on.
    code =
      for <<byte <- String.upcase(typed, :ascii)>>, byte not in ~c"\s\t\r\n-",
        into: "",
        do: <<byte>>

    if byte_size(code) == length and Enum.all?(:binary.bin_to_list(code), &(&1 in @alphabet)),
      do: {:ok, hash(code)},
      else: :error
  end

  def typed_hash(_typed, _length), do: :error

  defp random(length, symbols) when length(symbols) == length, do: List.to_string(symbols)

  # A byte below 240 maps evenly onto the 30 symbols; a higher one is drawn again.
  defp random(length, symbols) do
    case :crypto.strong_rand_bytes(1) do
      <<byte>> when byte < 240 -> random(length, [Enum.at(@alphabet, rem(byte, 30)) | symbols])
      _uneven -> random(length, symbols)
    end
  end
end
