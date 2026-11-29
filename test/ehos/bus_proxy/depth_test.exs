defmodule Ehos.BusProxy.DepthTest do
  use ExUnit.Case, async: true

  alias Ehos.BusProxy.Depth

  doctest Depth

  test "counts the arrays and objects open at once, not those that follow one another" do
    assert Depth.within?(~s({"messages": [{"payload": {}}, {"payload": {}}]}), 4)
    refute Depth.within?(~s({"messages": [{"payload": {"a": []}}]}), 4)
    assert Depth.within?("[" <> String.duplicate("[],", 10_000) <> "[]]", 2)
  end

  test "skips brackets inside strings, escaped quotes included" do
    assert Depth.within?(~s({"a": "[[[{{{", "b": "\\"[[["}), 1)
    refute Depth.within?(~s({"a": "\\\\", "b": [[]]}), 2)
  end
end
