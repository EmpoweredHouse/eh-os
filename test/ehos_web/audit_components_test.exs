defmodule EhosWeb.AuditComponentsTest do
  # How a row's details read: indented JSON, each piece with its kind.
  use ExUnit.Case, async: true

  alias EhosWeb.AuditComponents

  defp text(pieces), do: Enum.map_join(pieces, fn {_kind, text} -> text end)

  test "details read as the JSON they are, indented two spaces a level, keys in order" do
    details = %{"scope" => "openid", "audience" => "ehos", "roles" => ["a", "b"], "n" => 1}

    assert text(AuditComponents.json(details)) == """
           {
             "audience": "ehos",
             "n": 1,
             "roles": [
               "a",
               "b"
             ],
             "scope": "openid"
           }\
           """

    assert Jason.decode!(text(AuditComponents.json(details))) == details
  end

  test "each piece says what it is, for its colour" do
    pieces = AuditComponents.json(%{"granted" => [true, nil, "x"], "empty" => %{}})

    assert {:key, ~s("granted")} in pieces
    assert {:literal, "true"} in pieces
    assert {:literal, "null"} in pieces
    assert {:string, ~s("x")} in pieces
    assert {:punctuation, "{}"} in pieces
  end

  test "a value nested deeper than a reader follows is shown on one line" do
    deep = Enum.reduce(1..20, "x", fn _level, inner -> %{"a" => inner} end)
    pieces = AuditComponents.json(deep)

    assert Jason.decode!(text(pieces)) == deep
    assert Enum.count(pieces, &match?({:key, _}, &1)) == 8
    assert byte_size(text(pieces)) < 400
  end

  test "a string is escaped as JSON escapes it" do
    assert AuditComponents.json(~s(say "hi"\n)) == [{:string, ~s("say \\"hi\\"\\n")}]
  end
end
