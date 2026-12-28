defmodule EhosWeb.AddressRanges do
  @moduledoc """
  Reads the address ranges an administrator lists, such as `203.0.113.7` or `198.51.100.0/24`, and
  says whether an address is in one. An IPv4 address written as IPv6 (`::ffff:a.b.c.d`) is that
  IPv4 address, so a range of them has a prefix of at least 96.

  Written here because no dependency of EHOS reads ranges, and OTP has only `:inet.parse_address/1`.
  """

  import Bitwise

  @typedoc "A range: its first address as a number, its prefix's length, and its address's bits."
  @type range :: {non_neg_integer(), 0..128, 32 | 128}

  @doc """
  The ranges of `text`, separated by commas, or the first part that is no address or range.

      iex> EhosWeb.AddressRanges.parse("203.0.113.7,198.51.100.0/24")
      {:ok, [{3405803783, 32, 32}, {3325256704, 24, 32}]}
      iex> EhosWeb.AddressRanges.parse("203.0.113.0/33")
      {:error, "203.0.113.0/33"}
      iex> EhosWeb.AddressRanges.parse("")
      {:ok, []}
  """
  @spec parse(String.t()) :: {:ok, [range()]} | {:error, String.t()}
  def parse(text) do
    parts = String.split(text, ",", trim: true)

    case Enum.find(parts, &(range(&1) == :error)) do
      nil -> {:ok, Enum.map(parts, &range/1)}
      part -> {:error, part}
    end
  end

  @doc """
  Whether `address` is in one of `ranges`.

      iex> {:ok, ranges} = EhosWeb.AddressRanges.parse("198.51.100.0/24,2001:db8::/32")
      iex> EhosWeb.AddressRanges.member?(ranges, {198, 51, 100, 9})
      true
      iex> EhosWeb.AddressRanges.member?(ranges, {0x2001, 0xDB9, 0, 0, 0, 0, 0, 1})
      false
  """
  @spec member?([range()], :inet.ip_address()) :: boolean()
  def member?(ranges, address) do
    {number, bits} = number(address)

    Enum.any?(ranges, fn {first, prefix, range_bits} ->
      range_bits == bits and number >>> (bits - prefix) == first >>> (bits - prefix)
    end)
  end

  defp range(part) do
    {address, prefix} =
      case String.split(part, "/", parts: 2) do
        [address] -> {address, nil}
        [address, prefix] -> {address, prefix}
      end

    with {:ok, address} <- :inet.parse_strict_address(String.to_charlist(address)),
         {number, bits} = number(address),
         {:ok, prefix} <- prefix(prefix, bits, tuple_size(address)) do
      {number, prefix, bits}
    else
      _no_range -> :error
    end
  end

  defp prefix(nil, bits, _parts), do: {:ok, bits}

  # The prefix as it was written, less the 96 bits that say an IPv6 address holds an IPv4 one.
  defp prefix(text, bits, parts) do
    said = if parts == 8 and bits == 32, do: 96, else: 0

    case Integer.parse(text) do
      {prefix, ""} when (prefix - said) in 0..bits//1 -> {:ok, prefix - said}
      _no_prefix -> :error
    end
  end

  defp number({a, b, c, d}), do: {:binary.decode_unsigned(<<a, b, c, d>>), 32}

  defp number({0, 0, 0, 0, 0, 0xFFFF, ab, cd}), do: {ab <<< 16 ||| cd, 32}

  defp number(address) do
    bytes = for part <- Tuple.to_list(address), into: <<>>, do: <<part::16>>
    {:binary.decode_unsigned(bytes), 128}
  end
end
