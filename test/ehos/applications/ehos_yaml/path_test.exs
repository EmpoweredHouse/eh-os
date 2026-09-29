defmodule Ehos.Applications.EhosYaml.PathTest do
  use ExUnit.Case, async: true

  alias Ehos.Applications.EhosYaml.Path

  @document %{"serves" => [%{"port" => 1}], "0" => %{"a/b" => 1, "c~d" => 2}}

  test "a path is written as a reader looks for it" do
    assert Path.to_string([]) == ""
    assert Path.to_string(["serves", 1, "port"]) == "serves[1].port"
    assert Path.to_string([0, 2]) == "[0][2]"
    assert Path.to_string(["needs", "database", "migrate", 0]) == "needs.database.migrate[0]"
  end

  test "a key that could be read as another path, or as none, is quoted" do
    assert Path.to_string(["a.b"]) == ~s(["a.b"])
    assert Path.to_string(["a", "b"]) == "a.b"
    assert Path.to_string([""]) == ~s([""])
    assert Path.to_string(["serves", "x[0]", "port"]) == ~s(serves["x[0]"].port)
    assert Path.to_string(["1st"]) == ~s(["1st"])
  end

  test "a pointer's index into a list is an integer, and a key that looks like one is not" do
    assert Path.from_pointer("#", @document) == []
    assert Path.from_pointer("#/serves/0/port", @document) == ["serves", 0, "port"]
    assert Path.from_pointer("#/0/a~1b", @document) == ["0", "a/b"]
    assert Path.from_pointer("#/0/c~0d", @document) == ["0", "c~d"]
  end

  test "a pointer past what the document holds keeps its tokens as keys" do
    assert Path.from_pointer("#/serves/x/port", @document) == ["serves", "x", "port"]

    assert Path.from_pointer("#/serves/0/port/deeper", @document) == [
             "serves",
             0,
             "port",
             "deeper"
           ]
  end
end
