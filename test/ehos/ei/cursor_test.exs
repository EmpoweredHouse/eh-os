defmodule Ehos.Ei.CursorTest do
  use ExUnit.Case, async: true

  alias Ehos.Ei.Cursor

  @key String.duplicate("c", 32)
  @cursor %{
    recipient: "0f8e6c1a-5b7d-4e2f-9a31-6c2d8e4b7f10",
    generation: 1,
    environment: "production",
    application: "paper-mill",
    view: "plan_lines",
    kind: "rows",
    format: "sha256:5d0b8f0c",
    read_at: "2026-12-22T02:00:03.902114Z",
    changes: true,
    cursor: "the application's own cursor"
  }

  test "a sealed cursor unseals to what it holds, under the key it was sealed with, as often as it is sent" do
    {:ok, sealed} = Cursor.seal(@key, @cursor)

    assert Cursor.unseal(@key, sealed) == {:ok, @cursor}
    assert Cursor.unseal(@key, sealed) == {:ok, @cursor}
  end

  test "a cursor shows neither the application's cursor nor the recipient" do
    {:ok, sealed} = Cursor.seal(@key, @cursor)

    refute sealed =~ "own cursor"
    refute sealed =~ "0f8e6c1a"
    refute sealed =~ Base.url_encode64("the application's own cursor", padding: false)
  end

  test "refuses a cursor of another key, one changed, one sealed more than 24 hours ago, and one too long" do
    {:ok, sealed} = Cursor.seal(@key, @cursor)
    other = String.duplicate("o", 32)

    old =
      Plug.Crypto.encrypt(@key, "ehos-ei-cursor", @cursor,
        signed_at: System.system_time(:second) - 86_401
      )

    changed = changed(sealed)

    for cursor <- [changed, old, "", "x", String.duplicate("a", 8_193)] do
      assert Cursor.unseal(@key, cursor) == :invalid
    end

    assert Cursor.unseal(other, sealed) == :invalid
  end

  test "does not seal what a recipient could not send back" do
    assert Cursor.seal(@key, %{@cursor | cursor: String.duplicate("k", 8_000)}) == :too_long
  end

  # `sealed` with one character of its middle changed, not a separator.
  defp changed(sealed) do
    at = Enum.find(div(byte_size(sealed), 2)..byte_size(sealed), &(:binary.at(sealed, &1) != ?.))
    <<head::binary-size(^at), char, rest::binary>> = sealed
    head <> if(char == ?A, do: "B", else: "A") <> rest
  end
end
