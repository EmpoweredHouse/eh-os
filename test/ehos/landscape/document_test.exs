defmodule Ehos.Landscape.DocumentTest do
  # D-123's Confirmation, for what reads one document (#702): what is refused, what is skipped,
  # what is dropped, what is kept and by which digest, and how long the worst document takes.
  use ExUnit.Case, async: true

  alias Ehos.Landscape.Document

  @fixtures Path.join(Mix.Project.deps_paths()[:eh_os_contract_graph], "test/fixtures")

  defp fixture(name), do: @fixtures |> Path.join("domain.#{name}.json") |> File.read!()
  defp decoded(name), do: name |> fixture() |> Jason.decode!()
  defp read(application, %{} = document), do: Document.read(application, Jason.encode!(document))

  describe "a document EHOS keeps" do
    test "eh-os-contract's fixture domains are kept whole, named by EHOS's own digest" do
      for name <- ~w(ledger taxvision rehmed) do
        assert {:ok, kept} = Document.read(name, fixture(name))
        assert kept.document == decoded(name)
        assert kept.domain == name
        assert "sha256:" <> hex = kept.digest
        assert byte_size(hex) == 64
        refute kept.digest == kept.document["digest"]
      end
    end

    test "the digest is the canonical form's, whatever order the keys came in" do
      {:ok, kept} = Document.read("ledger", fixture("ledger"))

      reordered =
        decoded("ledger") |> Enum.reverse() |> Jason.OrderedObject.new() |> Jason.encode!()

      assert {:ok, %{digest: digest}} = Document.read("ledger", reordered)
      assert digest == kept.digest
    end
  end

  describe "what EHOS does not know is dropped" do
    test "a key it does not know, at the top and inside a node" do
      document =
        decoded("ledger")
        |> Map.put("drawn_by", "a newer engine")
        |> update_in(["nodes", "publication"], fn [first | rest] ->
          [Map.put(first, "colour", "red") | rest]
        end)

      assert {:ok, kept} = read("ledger", document)
      assert kept.document == decoded("ledger")
    end

    test "a kind of node or of relation it does not know" do
      document =
        decoded("ledger")
        |> put_in(["nodes", "hologram"], [%{"id" => "hologram:x"}])
        |> put_in(["relations", "teleports"], [%{"id" => "t", "from" => "a", "to" => "b"}])

      assert {:ok, kept} = read("ledger", document)
      assert kept.document == decoded("ledger")
    end

    test "a node with a value outside an enum goes, and the relations to it with it" do
      taxvision = decoded("taxvision")
      accountable = MapSet.new(taxvision["relations"]["accountable_for"], & &1["from"])
      actor = Enum.find(taxvision["nodes"]["actor"], &MapSet.member?(accountable, &1["id"]))
      assert actor

      unknown =
        update_in(taxvision, ["nodes", "actor"], fn actors ->
          Enum.map(actors, &if(&1 == actor, do: Map.put(&1, "actor_kind", "mythical"), else: &1))
        end)

      assert {:ok, kept} = read("taxvision", unknown)
      refute actor["id"] in Enum.map(kept.document["nodes"]["actor"], & &1["id"])

      for {_type, list} <- kept.document["relations"], relation <- list do
        refute actor["id"] in [relation["from"], relation["to"]]
      end
    end
  end

  describe "a document refused" do
    test "past the size EHOS reads" do
      bytes = String.duplicate(" ", Document.max_bytes() + 1)
      assert {:error, [reason]} = Document.read("ledger", bytes)
      assert reason =~ "at most #{Document.max_bytes()}"
    end

    test "not JSON, or not an object" do
      assert {:error, [reason]} = Document.read("ledger", "{\"schema\":")
      assert reason =~ "not JSON"

      assert {:error, ["the graph document must be a JSON object"]} =
               Document.read("ledger", "[]")
    end

    test "nesting past the bound, a list too long, an object of too many keys" do
      deep = Enum.reduce(1..(Document.max_depth() + 1), 1, fn _, inner -> [inner] end)
      assert {:error, [reason]} = read("ledger", %{"schema" => "x", "deep" => deep})
      assert reason =~ "nests deeper than #{Document.max_depth()}"

      long = List.duplicate(1, Document.max_items() + 1)
      assert {:error, [reason]} = read("ledger", %{"long" => long})
      assert reason =~ "at most #{Document.max_items()}"

      wide = Map.new(0..Document.max_keys(), &{"k#{&1}", &1})
      assert {:error, [reason]} = read("ledger", wide)
      assert reason =~ "at most #{Document.max_keys()}"
    end

    test "holding a NUL, in a version EHOS would read or one it would skip" do
      ledger =
        put_in(decoded("ledger"), ["nodes", "publication", Access.at(0), "label"], "a\u0000b")

      assert {:error, [reason]} = read("ledger", ledger)
      assert reason =~ "NUL"

      newer = %{"schema" => "eh_os_contract.graph.v2", "note" => "a\u0000b"}
      assert {:error, [reason]} = read("ledger", newer)
      assert reason =~ "NUL"
    end

    test "with a schema not of the format's form" do
      for schema <- ~w(eh_os_contract.graph.v0 eh_os_contract.graph.v01 eh_os_contract.graph.v1.0
                       eh_os_contract.graph.V2 eh_os_contract.graph.v10000 graph.v1) do
        assert {:error, [reason]} = read("ledger", Map.put(decoded("ledger"), "schema", schema)),
               schema

        assert reason =~ "eh_os_contract.graph.v<n>"
      end

      assert {:error, [reason]} = read("ledger", Map.delete(decoded("ledger"), "schema"))
      assert reason =~ "names no schema"
    end

    test "of version 1 and not a domain's" do
      assert {:error, [reason]} = read("ledger", Map.put(decoded("ledger"), "kind", "contract"))
      assert reason =~ "a domain's"
    end

    test "failing the copy of the schema, with the place of each reason" do
      document = put_in(decoded("ledger"), ["nodes", "publication", Access.at(0), "name"], 7)

      assert {:error, reasons} = read("ledger", document)
      assert Enum.any?(reasons, &(&1 =~ "/nodes/publication/0/name"))
    end

    test "publishing from a domain other than the one named as the application" do
      assert {:error, [reason]} = Document.read("payroll", fixture("ledger"))
      assert reason =~ "only the domain named as the application"
    end

    test "publishing under a name that begins with another application's, my under my-shop" do
      my =
        decoded("ledger")
        |> Map.put("name", "my")
        |> update_in(["nodes", "publication"], fn publications ->
          Enum.map(publications, &Map.update!(&1, "name", fn name -> "my-shop." <> name end))
        end)

      assert {:error, [reason | _]} = read("my", my)
      assert reason =~ ~s(does not begin with "my.")
    end

    test "a domain that only subscribes may name another application's facts" do
      rehmed = decoded("rehmed")
      assert rehmed["relations"]["publishes"] == []
      assert {:ok, _kept} = read("someone-else", rehmed)
    end

    test "with at most the reasons a manifest gives, each cut to its length" do
      long_name = String.duplicate("x", 1_000)

      document =
        update_in(decoded("taxvision"), ["nodes", "contract"], fn contracts ->
          for i <- 1..100,
              contract = hd(contracts),
              do: Map.put(contract, "id", i) |> Map.put("name", long_name)
        end)

      assert {:error, reasons} = read("taxvision", document)
      assert length(reasons) <= Document.max_reasons()
      assert Enum.all?(reasons, &(String.length(&1) <= Document.max_reason_length()))
    end
  end

  test "a document of another version of the format is skipped, its number kept" do
    assert {:skipped, 2} = read("ledger", %{"schema" => "eh_os_contract.graph.v2", "kind" => "x"})
    assert {:skipped, 9999} = read("ledger", %{"schema" => "eh_os_contract.graph.v9999"})
  end

  # .claude/review.md: the worst document the bounds let through is timed, its reasons included. A
  # megabyte of contracts, each wrong, is about the most reasons the copy's schema can find.
  test "the worst document the bounds let through is read in well under a second" do
    taxvision = decoded("taxvision")
    contract = hd(taxvision["nodes"]["contract"])
    one = byte_size(Jason.encode!(contract))
    many = div(Document.max_bytes() - 20_000, one + 1)

    worst =
      put_in(
        taxvision,
        ["nodes", "contract"],
        for(i <- 1..min(many, Document.max_items()), do: Map.put(contract, "id", i))
      )

    bytes = Jason.encode!(worst)
    assert byte_size(bytes) <= Document.max_bytes()

    {microseconds, {:error, reasons}} = :timer.tc(fn -> Document.read("taxvision", bytes) end)

    assert reasons != []
    assert microseconds < 1_000_000, "took #{div(microseconds, 1000)} ms"
  end
end
