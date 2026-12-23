defmodule Ehos.BundleTest do
  # D-146 (#1014): a bundle's index names the manifest and each graph document by path, size and
  # SHA-256, within D-123's bounds, and a client that writes one checks it against this schema.
  use ExUnit.Case, async: true

  alias Ehos.Bundle
  alias Ehos.Reductions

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

  test "refuses a size written with a fraction, which JSON Schema's integer takes" do
    assert refused_at(index([file("graph/a.json", 1.0)])) == [[]]
  end

  # EHOS will read an index from a request: a body of wrong entries costs what 512 of them do.
  test "refuses a list or a mapping far past its bounds before the schema reads it" do
    many = for _n <- 1..40_000, do: %{"x" => 1}
    many = index(many)
    {reductions, {:error, [reason]}} = Reductions.counted(fn -> Bundle.validate(many) end)
    assert reason.path == ["graph"]
    assert reductions < 1_000_000, "took #{reductions} reductions"

    keys = Map.new(1..40_000, &{"k#{&1}", &1})
    assert {:error, [%{path: []}]} = Bundle.validate(Map.merge(index(), keys))
  end

  test "says at most 50 reasons, each cut to 256 characters, at the worst its bounds let through" do
    wrong = for _n <- 1..512, do: %{"path" => 1, "bytes" => "x", "sha256" => nil}
    wrong = index(wrong)
    {reductions, {:error, reasons}} = Reductions.counted(fn -> Bundle.validate(wrong) end)
    assert length(reasons) == 51
    assert List.last(reasons).message =~ ~r/^and \d+ more, not listed$/
    assert reductions < 20_000_000, "took #{reductions} reductions"

    long = String.duplicate("k", 10_000)
    assert {:error, [%{path: [key]}]} = Bundle.validate(Map.put(index(), long, true))
    assert String.length(key) == 256
  end

  test "names each path once, as a file system that ignores case reads it" do
    assert refused_at(index([file("graph/a.json"), file("graph/A.json")])) == [["graph"]]
  end

  test "is the version priv/schemas holds" do
    assert {:ok, %{"title" => "ehos.bundle/v1"}} = Bundle.schema("ehos.bundle/v1")
    assert {:ok, %{"title" => "ehos.bundle/v2"}} = Bundle.schema("ehos.bundle/v2")
    assert {:ok, %{"title" => "ehos.bundle/v3"}} = Bundle.schema("ehos.bundle/v3")
    assert {:ok, %{"title" => "ehos.bundle/v4"}} = Bundle.schema("ehos.bundle/v4")

    assert Bundle.versions() == [
             "ehos.bundle/v1",
             "ehos.bundle/v2",
             "ehos.bundle/v3",
             "ehos.bundle/v4"
           ]
  end

  describe "ehos.bundle/v2 (D-175, #1599)" do
    @describetag evidence: "D-175"

    defp v2(fields \\ %{}), do: Map.merge(%{index([]) | "schema" => "ehos.bundle/v2"}, fields)

    test "takes one OpenAPI file at the bundle's root, of JSON or YAML, or none" do
      assert {:ok, _index} = Bundle.validate(v2())

      for path <- ["openapi.json", "openapi.yaml", "openapi.yml"] do
        assert {:ok, _index} = Bundle.validate(v2(%{"openapi" => file(path)})), path
      end
    end

    test "refuses an OpenAPI file past 1 MiB, elsewhere, or named twice" do
      assert ["openapi", "bytes"] in refused_at(
               v2(%{"openapi" => file("openapi.json", 1_048_577)})
             )

      for path <- ["api/openapi.json", "openapi.txt", "OpenAPI.json", "graph/openapi.json"] do
        assert ["openapi", "path"] in refused_at(v2(%{"openapi" => file(path)})), path
      end

      assert ["openapi", "sha256"] in refused_at(
               v2(%{"openapi" => %{file("openapi.json") | "sha256" => "no"}})
             )

      assert refused_at(v2(%{"openapi" => [file("openapi.json"), file("openapi.yaml")]})) != []
    end

    test "is refused by the version before it, which names no OpenAPI file" do
      assert ["openapi"] in refused_at(Map.put(index([]), "openapi", file("openapi.json")))
    end
  end

  describe "ehos.bundle/v3 (D-214, #2041)" do
    @describetag evidence: "D-214"

    defp v3(fields \\ %{}), do: Map.merge(%{index([]) | "schema" => "ehos.bundle/v3"}, fields)

    test "takes one assistant document at the bundle's root, or none, and an OpenAPI file" do
      assert {:ok, _index} = Bundle.validate(v3())
      assert {:ok, _index} = Bundle.validate(v3(%{"assistant" => file("ehos.assistant.json")}))
      assert {:ok, _index} = Bundle.validate(v3(%{"openapi" => file("openapi.json")}))
    end

    test "refuses an assistant document past 1 MiB, elsewhere, or under a path named twice" do
      assert ["assistant", "bytes"] in refused_at(
               v3(%{"assistant" => file("ehos.assistant.json", 1_048_577)})
             )

      for path <- ["assistant.json", "graph/ehos.assistant.json", "EHOS.assistant.json"] do
        assert ["assistant", "path"] in refused_at(v3(%{"assistant" => file(path)})), path
      end
    end

    test "is refused by the versions before it, which name no assistant document" do
      for version <- ["ehos.bundle/v1", "ehos.bundle/v2"] do
        index =
          Map.merge(index([]), %{"schema" => version, "assistant" => file("ehos.assistant.json")})

        assert ["assistant"] in refused_at(index), version
      end
    end
  end

  describe "ehos.bundle/v4 (D-EI)" do
    @describetag evidence: "D-EI"

    defp v4(fields \\ %{}), do: Map.merge(%{index([]) | "schema" => "ehos.bundle/v4"}, fields)

    test "takes one export document at the bundle's root, or none, beside an assistant document" do
      assert {:ok, _index} = Bundle.validate(v4())

      assert {:ok, _index} =
               Bundle.validate(
                 v4(%{
                   "assistant" => file("ehos.assistant.json"),
                   "ei_export" => file("ei_export.json")
                 })
               )
    end

    test "refuses an export document past 1 MiB, elsewhere, or under a path named twice" do
      assert ["ei_export", "bytes"] in refused_at(
               v4(%{"ei_export" => file("ei_export.json", 1_048_577)})
             )

      for path <- ["export.json", "graph/ei_export.json", "EI_EXPORT.json"] do
        assert ["ei_export", "path"] in refused_at(v4(%{"ei_export" => file(path)})), path
      end
    end

    test "is refused by the versions before it, which name no export document" do
      for version <- ["ehos.bundle/v1", "ehos.bundle/v2", "ehos.bundle/v3"] do
        index =
          Map.merge(index([]), %{"schema" => version, "ei_export" => file("ei_export.json")})

        assert ["ei_export"] in refused_at(index), version
      end
    end
  end
end
