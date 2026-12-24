defmodule Ehos.Accounts.CoseKeyTest do
  # D-257: a passkey's public key, kept as CBOR and read back as `wax_` reads it.
  use ExUnit.Case, async: true

  alias Ehos.Accounts.SecondFactor.CoseKey

  @moduletag evidence: "D-257"

  test "reads back the key it kept, a binary that is valid text included" do
    key = %{1 => 2, 3 => -7, -1 => 1, -2 => "abc", -3 => <<0, 255, 16>>}

    assert {:ok, kept} = CoseKey.dump(key)
    assert CoseKey.load(kept) == {:ok, key}

    assert CBOR.decode(kept) ==
             {:ok,
              %{
                key
                | -2 => %CBOR.Tag{tag: :bytes, value: "abc"},
                  -3 => %CBOR.Tag{tag: :bytes, value: <<0, 255, 16>>}
              }, ""}
  end

  test "reads nothing from bytes that are not a key" do
    assert CoseKey.load(<<0xFF, 0x00>>) == :error
    assert CoseKey.load(CBOR.encode([1, 2])) == :error
  end
end
