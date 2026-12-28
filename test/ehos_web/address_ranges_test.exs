defmodule EhosWeb.AddressRangesTest do
  use ExUnit.Case, async: true

  alias EhosWeb.AddressRanges

  doctest AddressRanges

  test "an address alone is itself, and a range is every address under its prefix" do
    {:ok, ranges} = AddressRanges.parse("203.0.113.7,198.51.100.128/25,2001:db8:1::/48")

    for address <- [
          {203, 0, 113, 7},
          {198, 51, 100, 128},
          {198, 51, 100, 255},
          {0x2001, 0xDB8, 1, 0xFFFF, 0, 0, 0, 1},
          # An IPv4 address, as a socket of both families names it.
          {0, 0, 0, 0, 0, 0xFFFF, 0xCB00, 0x7107}
        ],
        do: assert(AddressRanges.member?(ranges, address), inspect(address))

    for address <- [
          {203, 0, 113, 8},
          {198, 51, 100, 127},
          {0x2001, 0xDB8, 2, 0, 0, 0, 0, 1},
          {0, 0, 0, 0, 0, 0, 0xCB00, 0x7107}
        ],
        do: refute(AddressRanges.member?(ranges, address), inspect(address))
  end

  test "a range of every address holds each one of its family" do
    {:ok, ranges} = AddressRanges.parse("0.0.0.0/0")

    assert AddressRanges.member?(ranges, {192, 0, 2, 1})
    refute AddressRanges.member?(ranges, {0x2001, 0xDB8, 0, 0, 0, 0, 0, 1})
  end

  test "a range of IPv4 addresses written as IPv6 is that IPv4 range" do
    assert AddressRanges.parse("::ffff:198.51.100.0/120") ==
             AddressRanges.parse("198.51.100.0/24")

    assert AddressRanges.parse("::ffff:0.0.0.0/95") == {:error, "::ffff:0.0.0.0/95"}
  end

  test "names the first part that is no address or range" do
    for part <- [
          "office.example.com",
          "203.0.113",
          "203.0.113.0/",
          "203.0.113.0/-1",
          "::/129",
          " "
        ] do
      assert AddressRanges.parse("192.0.2.1," <> part <> ",also-wrong") == {:error, part}
    end
  end
end
