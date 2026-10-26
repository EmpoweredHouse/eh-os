defmodule Ehos.BundleTest do
  # D-146 (#1014): a bundle's index names the manifest and each graph document by path, size and
  # SHA-256, within D-123's bounds, and a client that writes one checks it against this schema.
  use ExUnit.Case, async: true

  alias Ehos.Bundle

  @moduletag evidence: "D-146"

  @digest String.duplicate("a", 64)

  defp file(path, bytes \\ 100), do: %{"path" => path, "bytes" => bytes, "sha256" => @digest}

  defp index(graph \\ [file("graph/domain.Lending.Domain.json")]),
    do: %{
      "schema" => "ehos.bundle/v1",
      "manifest" => file("ehos.manifest.json"),
      "graph" => graph
    }

  defp refused_at(index) do
    assert {:error, reasons} = Bundle.validate(index)
    Enum.map(reasons, & &1.path)
  end

  test "takes a manifest and graph documents, and an application with no contracts" do
    assert {:ok, _index} = Bundle.validate(index())
    assert {:ok, _index} = Bundle.validate(index([]))
  end

  test "refuses an index without its version, or of one EHOS does not read" do
    assert refused_at(Map.delete(index(), "schema")) == [["schema"]]
    assert refused_at(%{index() | "schema" => "ehos.bundle/v0"}) == [["schema"]]
    assert refused_at([]) == [[]]
  end

  test "keeps the manifest at the bundle's root, and each graph document under graph/" do
    assert ["manifest", "path"] in refused_at(%{index() | "manifest" => file("manifest.json")})

    for path <- [
          "domain.json",
          "graph/../ehos.manifest.json",
          "graph/sub/domain.json",
          "/graph/domain.json",
          "graph/.hidden.json",
          "graph/domain.json\n"
        ] do
      assert ["graph", 0, "path"] in refused_at(index([file(path)])), path
    end
  end

  test "refuses a digest that is not SHA-256 in lowercase hexadecimal, and a missing field" do
    upper = %{file("graph/a.json") | "sha256" => String.upcase(@digest)}
    assert ["graph", 0, "sha256"] in refused_at(index([upper]))

    assert ["graph", 0, "bytes"] in refused_at(index([Map.delete(file("graph/a.json"), "bytes")]))
    assert ["extra"] in refused_at(Map.put(index(), "extra", true))
  end

  test "keeps D-123's bounds: 512 documents, 1 MiB each, 32 MiB in all" do
    many = for n <- 1..513, do: file("graph/contract.c#{n}.json")
    assert ["graph"] in refused_at(index(many))

    assert ["graph", 0, "bytes"] in refused_at(index([file("graph/a.json", 1_048_577)]))

    assert ["manifest", "bytes"] in refused_at(%{
             index()
             | "manifest" => file("ehos.manifest.json", 0)
           })

    full = for n <- 1..32, do: file("graph/contract.c#{n}.json", 1_048_576)
    assert {:ok, _index} = Bundle.validate(index(full))
    assert refused_at(index(full ++ [file("graph/one.more.json", 1)])) == [["graph"]]
  end

  test "names each path once, as a file system that ignores case reads it" do
    assert refused_at(index([file("graph/a.json"), file("graph/A.json")])) == [["graph"]]
  end

  test "is served by no one yet, and published as priv/schemas holds it" do
    assert {:ok, %{"title" => "ehos.bundle/v1"}} = Bundle.schema("ehos.bundle/v1")
    assert Bundle.versions() == ["ehos.bundle/v1"]
  end
end
