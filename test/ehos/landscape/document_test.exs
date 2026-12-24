defmodule Ehos.Landscape.DocumentTest do
  # D-123's Confirmation, for what reads one document (#702): what is refused, what is skipped,
  # what is dropped, and what is kept and by which digest. How long the worst document takes is
  # `Ehos.Landscape.DocumentBoundsTest`'s (#713).
  use ExUnit.Case, async: true

  alias Ehos.Landscape.Document

  @fixtures Path.join(Mix.Project.deps_paths()[:ehos_contract_graph], "test/fixtures")

  doctest Document

  defp fixture(name), do: @fixtures |> Path.join("domain.#{name}.json") |> File.read!()
  defp decoded(name), do: name |> fixture() |> Jason.decode!()
  defp read(application, %{} = document), do: Document.read(application, Jason.encode!(document))

  defp node_ids(document),
    do: for({_kind, list} <- document["nodes"], node <- list, into: MapSet.new(), do: node["id"])

  # Every string an entry holds that is the id of a node of the document as it came: what EHOS
  # keeps names no node it dropped.
  defp names_only_kept_nodes?(kept, original) do
    ids = node_ids(original)
    kept_ids = node_ids(kept)

    for section <- ["nodes", "relations"],
        {_kind, list} <- kept[section],
        entry <- list,
        name <- strings(Map.delete(entry, "id")),
        MapSet.member?(ids, name),
        reduce: true do
      ok -> ok and MapSet.member?(kept_ids, name)
    end
  end

  defp strings(value) when is_binary(value), do: [value]
  defp strings(value) when is_list(value), do: Enum.flat_map(value, &strings/1)
  defp strings(%{} = value), do: value |> Map.values() |> Enum.flat_map(&strings/1)
  defp strings(_other), do: []

  describe "a document EHOS keeps" do
    test "ehos_contract's fixture domains are kept whole, named by EHOS's own digest" do
      for name <- ~w(ledger billing lending) do
        assert {:ok, kept} = Document.read(name, fixture(name))
        assert kept.document == decoded(name)
        assert kept.domain == name
        assert "sha256:" <> hex = kept.digest
        assert byte_size(hex) == 64
        refute kept.digest == kept.document["digest"]
      end
    end

    # #893: the schema's `$` ends the text, which JSV's PCRE would let pass before a line break.
    test "a value held to a pattern is refused with a line break at its end" do
      document = decoded("ledger")

      assert {:error, ["/digest: value does not conform to pattern " <> _]} =
               read("ledger", %{document | "digest" => document["digest"] <> "\n"})
    end

    test "the digest is the canonical form's, whatever order the keys came in" do
      {:ok, kept} = Document.read("ledger", fixture("ledger"))

      reordered =
        decoded("ledger") |> Enum.reverse() |> Jason.OrderedObject.new() |> Jason.encode!()

      assert {:ok, %{digest: digest}} = Document.read("ledger", reordered)
      assert digest == kept.digest
    end

    # ehos_contract#724: what a declaration is for, in the process owner's words, which the panel
    # shows. The digest is the kept document's, so a document without one keeps its digest.
    test "a description on a node is kept, and only its document's digest changes" do
      {:ok, plain} = Document.read("ledger", fixture("ledger"))

      described =
        update_in(decoded("ledger"), ["nodes", "contract"], fn [bookkeeping | rest] ->
          [Map.put(bookkeeping, "description", "Books each month.\nCloses it once.") | rest]
        end)

      assert {:ok, kept} = read("ledger", described)
      assert kept.document == described
      refute kept.digest == plain.digest
      assert plain.document == decoded("ledger")
    end

    # ehos_contract#683: the application's own code loading sample data, and what it may not issue.
    test "a seed actor is kept, with what it may not issue" do
      seed = %{
        "id" => "actor:Billing.Domain:seed",
        "name" => "seed",
        "label" => "Seed",
        "actor_kind" => "seed",
        "source" => nil,
        "capabilities" => [],
        "not_seeded" => [%{"name" => "write_off_payment", "reason" => "Money leaves."}]
      }

      seeded = update_in(decoded("billing"), ["nodes", "actor"], &(&1 ++ [seed]))

      assert {:ok, kept} = read("billing", seeded)
      assert kept.document == seeded
    end

    test "a description longer than the format allows is refused with its place" do
      long =
        update_in(decoded("ledger"), ["nodes", "event"], fn [event | rest] ->
          [Map.put(event, "description", String.duplicate("a", 501)) | rest]
        end)

      assert {:error, [reason]} = read("ledger", long)
      assert reason =~ "/nodes/event/0/description"
    end

    # #963: the library's new name, and its old one, which past deployments' documents keep.
    test "under either name of the contract library, as one document of one digest" do
      {:ok, kept} = Document.read("ledger", fixture("ledger"))

      for schema <- ~w(ehos_contract.graph.v1 eh_os_contract.graph.v1) do
        assert {:ok, renamed} = read("ledger", Map.put(decoded("ledger"), "schema", schema))
        assert renamed == kept
      end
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
      billing = decoded("billing")
      accountable = MapSet.new(billing["relations"]["accountable_for"], & &1["from"])
      actor = Enum.find(billing["nodes"]["actor"], &MapSet.member?(accountable, &1["id"]))
      assert actor

      unknown =
        update_in(billing, ["nodes", "actor"], fn actors ->
          Enum.map(actors, &if(&1 == actor, do: Map.put(&1, "actor_kind", "mythical"), else: &1))
        end)

      assert {:ok, kept} = read("billing", unknown)
      refute actor["id"] in Enum.map(kept.document["nodes"]["actor"], & &1["id"])

      for {_type, list} <- kept.document["relations"], relation <- list do
        refute actor["id"] in [relation["from"], relation["to"]]
      end
    end

    test "a field holding a value the schema does not know drops the node it is in" do
      lending = decoded("lending")
      [entity] = lending["nodes"]["entity"]

      unknown =
        put_in(lending, ["nodes", "entity"], [
          update_in(entity, ["fields", Access.at(0)], &Map.put(&1, "kept", "somewhere_new"))
        ])

      assert {:ok, kept} = read("lending", unknown)
      assert kept.document["nodes"]["entity"] == []
      assert names_only_kept_nodes?(kept.document, lending)
    end

    test "a field's type of a shape the schema does not know drops its node, not the document" do
      lending = decoded("lending")
      [money | rest] = lending["nodes"]["value"]

      shaped =
        put_in(lending, ["nodes", "value"], [Map.put(money, "type", %{"map" => "string"}) | rest])

      assert {:ok, kept} = read("lending", shaped)
      refute money["id"] in node_ids(kept.document)
      assert names_only_kept_nodes?(kept.document, lending)
    end

    test "a subdomain dropped takes what names it, and what names that, and nothing else" do
      lending = decoded("lending")
      [core | rest] = lending["nodes"]["subdomain"]

      unknown =
        put_in(lending, ["nodes", "subdomain"], [Map.put(core, "type", "mythical") | rest])

      assert {:ok, kept} = read("lending", unknown)
      refute core["id"] in node_ids(kept.document)

      refute Enum.any?(kept.document["nodes"]["context"], &(&1["subdomain"] == core["id"]))
      assert length(kept.document["nodes"]["subdomain"]) == length(rest)
      assert names_only_kept_nodes?(kept.document, lending)
    end
  end

  describe "a refusal says why" do
    test "a value of the wrong type deep inside a node is refused with its place" do
      lending = decoded("lending")
      [entity] = lending["nodes"]["entity"]

      wrong =
        put_in(lending, ["nodes", "entity"], [
          put_in(entity, ["fields", Access.at(0), "name"], 7)
        ])

      assert {:error, [_ | _] = reasons} = read("lending", wrong)
      assert Enum.any?(reasons, &(&1 =~ "/nodes/entity/0/fields/0/name"))
    end

    test "two nodes of one id" do
      billing = decoded("billing")
      [publication] = billing["nodes"]["publication"]
      twice = put_in(billing, ["nodes", "publication"], [publication, publication])

      assert {:error, [reason]} = read("billing", twice)
      assert reason =~ "two nodes have the id"
    end

    test "a publishes relation to no publication of the document" do
      billing = decoded("billing")

      dangling =
        update_in(billing, ["relations", "publishes"], fn [relation] ->
          [Map.put(relation, "to", "billing.anything")]
        end)

      assert {:error, [reason]} = read("billing", dangling)
      assert reason =~ "no publication of the document"
    end

    test "a key with a NUL is refused for the NUL, before a bound would quote it" do
      long = List.duplicate(0, Document.max_items() + 1)
      assert {:error, [reason]} = read("ledger", %{"a\u0000b" => long})
      assert reason =~ "NUL"
      refute String.contains?(reason, <<0>>)
    end

    test "a key with a line break or a direction mark is quoted in a reason, never written raw" do
      long = List.duplicate(0, Document.max_items() + 1)
      assert {:error, [reason]} = read("ledger", %{"a\nb\u202Ec" => long})
      refute reason =~ "\n"
      refute reason =~ "\u202E"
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

      assert Document.read("ledger", "[]") ==
               {:error, ["the graph document must be a JSON object"]}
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
                       eh_os_contract.graph.V2 ehos_contract.graph.V2 eh_os_contract.graph.v10000
                       graph.v1 ehos_contract.graph.v0 ehos_contract.graph.v10000 ehoscontract.graph.v1
                       eh-os-contract.graph.v1 xehos_contract.graph.v1 ehos_contractXgraph.v1
                       ehos_contract.graphXv1) ++ ["ehos_contract.graph.v1\n"] do
        assert {:error, [reason]} = read("ledger", Map.put(decoded("ledger"), "schema", schema)),
               schema

        assert reason =~ "ehos_contract.graph.v<n> (or eh_os_contract.graph.v<n>)"
      end

      assert {:error, [reason]} = read("ledger", Map.delete(decoded("ledger"), "schema"))
      assert reason =~ "names no schema"
    end

    test "of version 1 and of a kind EHOS does not take" do
      assert {:error, [reason]} = read("ledger", Map.put(decoded("ledger"), "kind", "unit"))
      assert reason =~ ~s(kind is "unit")
    end

    # D-134: each kind is read against its own definition.
    test "of version 1, a contract's by its kind and a domain's by its shape" do
      assert {:error, reasons} = read("ledger", Map.put(decoded("ledger"), "kind", "contract"))
      assert Enum.any?(reasons, &(&1 =~ "'contract'"))
    end

    test "failing the schema, with the place of each reason" do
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

    test "a domain that only subscribes may name another application's events" do
      # ledger, publishing nothing of its own, still subscribing to billing's and payroll's names.
      subscriber = put_in(decoded("ledger"), ["relations", "publishes"], [])
      assert [_ | _] = subscriber["relations"]["subscribed_by"]
      assert {:ok, _kept} = read("someone-else", subscriber)
    end

    test "with at most the reasons a manifest gives, each cut to its length" do
      long_name = String.duplicate("x", 1_000)

      document =
        update_in(decoded("billing"), ["nodes", "contract"], fn contracts ->
          for i <- 1..100,
              contract = hd(contracts),
              do: Map.put(contract, "id", i) |> Map.put("name", long_name)
        end)

      assert {:error, reasons} = read("billing", document)
      assert length(reasons) <= Document.max_reasons()
      assert Enum.all?(reasons, &(String.length(&1) <= Document.max_reason_length()))
    end
  end

  # D-91: what `GET /api/v1` says EHOS accepts is what it reads, under each name it lists.
  test "every version it lists is read, and the next one skipped" do
    for version <- Document.versions() do
      [library, "v" <> number] = String.split(version, ".graph/")
      schema = "#{library}.graph.v#{number}"

      assert {:ok, _kept} = read("ledger", Map.put(decoded("ledger"), "schema", schema))

      next = String.to_integer(number) + 1
      assert read("ledger", %{"schema" => "#{library}.graph.v#{next}"}) == {:skipped, next}
    end
  end

  test "a document of another version of the format is skipped, its number kept" do
    assert read("ledger", %{"schema" => "eh_os_contract.graph.v2", "kind" => "x"}) ==
             {:skipped, 2}

    assert read("ledger", %{"schema" => "eh_os_contract.graph.v9999"}) == {:skipped, 9999}
    assert read("ledger", %{"schema" => "ehos_contract.graph.v3"}) == {:skipped, 3}
  end

  # .claude/review.md: the worst documents the bounds let through are timed, their reasons
  # included. JSV's account of what it finds wrong costs in proportion to how much, so each shape
  # fills a bound with wrong values: every list of the document, one node, many nodes, one key.
  describe "a document refused for its shape, never crashing on it" do
    test "a kind of node or relation that is not a list" do
      for {path, value} <- [
            {["nodes", "contract"], %{"a" => 1}},
            {["nodes", "publication"], %{"a" => 1}},
            {["relations", "publishes"], %{"a" => 1}},
            {["nodes", "contract"], "x"}
          ] do
        assert {:error, [_ | _] = reasons} =
                 read("ledger", put_in(decoded("ledger"), path, value)),
               inspect(path)

        assert Enum.any?(reasons, &(&1 =~ "/" <> Enum.join(path, "/"))), inspect(reasons)
      end
    end

    test "a document with no relations, a node of it dropped, is told relations are required" do
      ledger = decoded("ledger")
      [subdomain | rest] = ledger["nodes"]["subdomain"]

      document =
        ledger
        |> Map.delete("relations")
        |> put_in(["nodes", "subdomain"], [Map.put(subdomain, "type", "mythical") | rest])

      assert {:error, reasons} = read("ledger", document)
      assert Enum.any?(reasons, &(&1 =~ "relations"))
      refute Enum.any?(reasons, &(&1 =~ "/relations:"))
    end
  end

  # D-134 (#884): a contract's and a process module's documents, read as a domain's are.
  describe "a contract's or a process module's document" do
    defp part(file), do: @fixtures |> Path.join("#{file}.json") |> File.read!()

    test "ehos_contract's fixtures are kept whole, with what places them in their domain" do
      for {application, file, kind, name, module} <- [
            {"lending", "lending.circulation", "contract", "lending.circulation",
             "Lending.Domain"},
            {"billing", "billing.subscriptions", "contract", "billing.subscriptions",
             "Billing.Domain"},
            {"fulfilment", "process.fulfilment.order", "process", "fulfilment.order",
             "Fulfilment.Domain"}
          ] do
        assert {:ok, kept} = Document.read(application, part(file))
        assert kept.document == Jason.decode!(part(file))
        assert %{kind: ^kind, name: ^name, module: ^module, domain: nil} = kept
        assert "sha256:" <> _ = kept.digest
      end
    end

    # The renderer's own fixture's relations with a `match`, whose definition says by a oneOf beside
    # its properties which are required, were dropped as values EHOS did not know.
    test "a relation whose definition requires one of its properties is kept" do
      {:ok, kept} = Document.read("lending", part("lending.circulation"))
      assert [_ | _] = kept.document["relations"]["consulted_by"]
      assert [_ | _] = kept.document["scenarios"]["process_manager"]
    end

    test "a description at the top of a contract's document is kept" do
      described =
        part("lending.circulation") |> Jason.decode!() |> Map.put("description", "Lends.")

      assert {:ok, kept} = Document.read("lending", Jason.encode!(described))
      assert kept.document["description"] == "Lends."
    end

    test "what a command says of the seed is kept" do
      seeded =
        part("lending.circulation")
        |> Jason.decode!()
        |> update_in(["nodes", "command"], fn [command | rest] ->
          [Map.merge(command, %{"seed" => "not_seeded", "not_seeded_because" => "Money."}) | rest]
        end)

      assert {:ok, kept} = Document.read("lending", Jason.encode!(seeded))
      assert kept.document == seeded
    end

    test "a contract that publishes says so, and one that does not, not" do
      assert {:ok, %{publishes: true}} = Document.read("billing", part("billing.subscriptions"))
      assert {:ok, %{publishes: false}} = Document.read("billing", part("billing.payments"))
    end

    test "a contract publishing under another application's name is refused" do
      assert {:error, [reason]} = Document.read("ledger", part("billing.subscriptions"))
      assert reason =~ ~s(it publishes under "billing.invoice.issued.v1")
      assert reason =~ ~s(does not begin with "ledger.")
    end

    test "a scenario is validated entry by entry, with its place" do
      document =
        "lending.circulation"
        |> part()
        |> Jason.decode!()
        |> put_in(["scenarios", "process_manager", Access.at(0), "description"], 7)

      assert {:error, reasons} = read("lending", document)
      assert Enum.any?(reasons, &(&1 =~ "/scenarios/process_manager/0/description"))
    end

    test "a scenario about a node EHOS dropped goes with it" do
      original = Jason.decode!(part("lending.circulation"))
      [unit | _] = original["nodes"]["unit"]

      # A kind of unit a newer engine might write: the unit is dropped, and what names it with it.
      document =
        update_in(original, ["nodes", "unit"], fn [first | rest] ->
          [Map.put(first, "unit_kind", "a_newer_kind") | rest]
        end)

      assert {:ok, kept} = read("lending", document)
      refute Enum.any?(kept.document["nodes"]["unit"], &(&1["id"] == unit["id"]))

      about =
        &Enum.filter(&1["scenarios"]["unit"], fn scenario -> scenario["target"] == unit["id"] end)

      assert [_ | _] = about.(original)
      assert about.(kept.document) == []
    end
  end
end
