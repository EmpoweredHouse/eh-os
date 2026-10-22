defmodule Ehos.Landscape.PartsTest do
  # D-134's Confirmation, for what a deployment's contracts' and process modules' graph documents
  # must agree with (#884): their domain's document, carried beside them, names each, one document
  # for each, and only the domain named as the application publishes. What keeping them does is
  # `Ehos.Landscape.KeepingTest`'s.
  use ExUnit.Case, async: true

  import Ehos.GraphDocumentFixtures

  alias Ehos.Landscape

  @moduletag evidence: "D-134"

  defp domain(name, change),
    do: name |> graph_fixture() |> Jason.decode!() |> change.() |> Jason.encode!()

  describe "a domain's document with its parts" do
    test "is read, each part placed in its domain, domains first as they came" do
      documents = [
        graph_fixture("fulfilment"),
        part_fixture("fulfilment.shipping"),
        part_fixture("process.fulfilment.order"),
        part_fixture("fulfilment.warehouse")
      ]

      assert {:ok, %{documents: kept, skipped: []}} = Landscape.read("fulfilment", documents)

      assert Enum.map(kept, &{&1.kind, &1.name, &1.domain}) == [
               {"domain", nil, "fulfilment"},
               {"contract", "fulfilment.shipping", "fulfilment"},
               {"process", "fulfilment.order", "fulfilment"},
               {"contract", "fulfilment.warehouse", "fulfilment"}
             ]
    end

    test "with a contract that publishes, of the domain named as the application" do
      documents = [graph_fixture("billing"), part_fixture("billing.subscriptions")]
      assert {:ok, %{documents: [_, %{publishes: true}]}} = Landscape.read("billing", documents)
    end

    test "a part of another version is skipped, and needs no domain's document" do
      contract =
        "lending.circulation"
        |> part_fixture()
        |> Jason.decode!()
        |> Map.put("schema", "eh_os_contract.graph.v2")
        |> Jason.encode!()

      assert {:ok, %{documents: [], skipped: [2]}} = Landscape.read("lending", [contract])
    end
  end

  describe "a part is refused" do
    test "without its domain's document" do
      assert {:error, [reason]} =
               Landscape.read("lending", [part_fixture("lending.circulation")])

      assert reason =~ "graph document 1: "
      assert reason =~ ~s(the contract "lending.circulation" is of the domain "Lending.Domain")
      assert reason =~ "does not carry"
    end

    test "with only a domain document of another version" do
      lending =
        domain("lending", &Map.put(&1, "schema", "eh_os_contract.graph.v2"))

      assert {:error, [reason]} =
               Landscape.read("lending", [lending, part_fixture("lending.membership")])

      assert reason =~ "graph document 2: "
      assert reason =~ "does not carry"
    end

    test "when its domain's document does not name it" do
      lending =
        domain("lending", fn document ->
          update_in(document, ["nodes", "contract"], fn contracts ->
            Enum.reject(contracts, &(&1["name"] == "lending.membership"))
          end)
        end)

      assert {:error, [reason]} =
               Landscape.read("lending", [lending, part_fixture("lending.membership")])

      assert reason ==
               ~s(graph document 2: the domain "lending"'s graph document names no contract "lending.membership")
    end

    test "when a process module's is not named among the domain's process modules" do
      process =
        "process.fulfilment.order"
        |> part_fixture()
        |> Jason.decode!()
        |> Map.put("process", "fulfilment.refund")
        |> Jason.encode!()

      assert {:error, [reason]} =
               Landscape.read("fulfilment", [graph_fixture("fulfilment"), process])

      assert reason =~ ~s(names no process module "fulfilment.refund")
    end

    test "beside two domains' documents of the module it names" do
      other = domain("lending", &Map.put(&1, "name", "lending_too"))

      assert {:error, [reason]} =
               Landscape.read("lending", [
                 graph_fixture("lending"),
                 other,
                 part_fixture("lending.circulation")
               ])

      assert reason =~
               ~s(2 graph documents of version 1 describe a domain of the module "Lending.Domain")

      # Without a part that names it, as D-123 took them.
      assert {:ok, _} = Landscape.read("lending", [graph_fixture("lending"), other])
    end

    test "when two describe the same contract" do
      documents = [
        graph_fixture("lending"),
        part_fixture("lending.circulation"),
        part_fixture("lending.circulation")
      ]

      assert {:error, [reason]} = Landscape.read("lending", documents)

      assert reason =~
               ~s(2 graph documents of version 1 describe the contract "lending.circulation")
    end

    test "when it publishes and its domain is not the one named as the application" do
      # Billing's domain, under another name and publishing nothing itself, of an application
      # whose names begin as the contract's do.
      invoicing =
        domain("billing", fn document ->
          document |> Map.put("name", "invoicing") |> put_in(["relations", "publishes"], [])
        end)

      assert {:error, [reason]} =
               Landscape.read("billing", [invoicing, part_fixture("billing.subscriptions")])

      assert reason =~
               ~s(the contract "billing.subscriptions" of the domain "invoicing" publishes)

      assert reason =~ ~s(only the domain named as the application, "billing", may)
    end
  end

  describe "the set is refused" do
    test "past the number of documents a deployment may carry" do
      documents = List.duplicate("{}", Landscape.max_documents() + 1)

      assert {:error, [reason]} = Landscape.read("lending", documents)
      assert reason =~ "more than #{Landscape.max_documents()} graph documents"
    end

    test "past the bytes they may be in all, before any is read" do
      each = Landscape.max_document_bytes()
      count = div(Landscape.max_total_bytes(), each) + 1
      documents = List.duplicate(String.duplicate(" ", each), count)

      assert count <= Landscape.max_documents()
      assert {:error, [reason]} = Landscape.read("lending", documents)
      assert reason =~ "more than #{Landscape.max_total_bytes()} bytes in all"
    end
  end
end
