defmodule Ehos.Landscape.DocumentBoundsTest do
  # D-123's Confirmation, for how long the worst document a bound lets through takes to read (#702).
  # Not async (#713): ExUnit runs this module alone once the async ones are done, so a run times
  # `Document.read/2`, not the other modules beside it on a busy runner; and the fastest of three
  # runs is taken, so a pause of the collector or the scheduler is not counted either.
  use ExUnit.Case, async: false

  alias Ehos.Landscape.Document

  # The longest a read of the worst document may take, alone.
  @bound_ms 500

  # A refusal of a field's value, which only validation gives: not a bound's refusal at a field.
  @wrong_field ~r"/fields/\d+/\w+: value is not of type"

  @fixtures Path.join(Mix.Project.deps_paths()[:eh_os_contract_graph], "test/fixtures")

  defp fixture(name), do: @fixtures |> Path.join("domain.#{name}.json") |> File.read!()
  defp decoded(name), do: name |> fixture() |> Jason.decode!()

  describe "the worst documents the bounds let through" do
    setup do
      # The first read builds the schema's validators, once per node.
      Document.read("ledger", fixture("ledger"))
      :ok
    end

    test "every list of nodes and relations full of empty objects" do
      ledger = decoded("ledger")

      kinds =
        for section <- ["nodes", "relations"], {kind, _} <- ledger[section], do: {section, kind}

      per = div(Document.max_values() - 100, length(kinds))

      worst =
        Enum.reduce(kinds, ledger, fn {section, kind}, document ->
          put_in(document, [section, kind], List.duplicate(%{}, per))
        end)

      # Refused at an entry for what it lacks, so the read reached the entries.
      assert_quick(worst, ~r"^/(nodes|relations)/[^:]+: propert(y|ies) .* (is|are) required")
    end

    test "one node as large as a node may be, every value in it wrong" do
      rehmed = decoded("rehmed")
      [entity] = rehmed["nodes"]["entity"]
      field = %{"name" => 1, "label" => 1, "required" => 1, "type" => "id"}
      # A field holds five values: as many fields as the node's bound lets through, not more,
      # which the bound would refuse before anything is validated.
      fields = List.duplicate(field, div(Document.max_entry_values(), 5) - 10)

      assert_quick(
        put_in(rehmed, ["nodes", "entity"], [Map.put(entity, "fields", fields)]),
        @wrong_field
      )
    end

    test "as many nodes as fit, each wrong" do
      rehmed = decoded("rehmed")
      [entity] = rehmed["nodes"]["entity"]
      field = %{"name" => 1, "label" => 1, "required" => 1, "type" => "id"}

      one = Map.merge(entity, %{"id" => "entity:99999", "fields" => [field, field, field]})
      fit = div(Document.max_bytes() - 50_000, byte_size(Jason.encode!(one)) + 1)

      entities =
        for i <- 1..min(fit, div(Document.max_values() - 1000, 5)),
            do: Map.merge(one, %{"id" => "entity:#{i}"})

      # Refused for its fields' values, so the read reached validating them.
      assert_quick(put_in(rehmed, ["nodes", "entity"], entities), @wrong_field)
    end

    test "one node of many numbers, refused at the node's bound" do
      taxvision = decoded("taxvision")
      [actor | rest] = taxvision["nodes"]["actor"]
      numbers = Enum.to_list(1..10_000)

      big =
        Map.merge(actor, %{
          "scope" => numbers,
          "responsibilities" => numbers,
          "capabilities" => numbers
        })

      assert_quick(put_in(taxvision, ["nodes", "actor"], [big | rest]))
    end

    test "dropped nodes sharing one id, each named by many others" do
      ledger = decoded("ledger")
      [subdomain | others] = ledger["nodes"]["subdomain"]
      dropped = Map.put(subdomain, "type", "mythical")
      subjects = for _ <- 1..4_000, do: %{"id" => "subject:x", "source" => subdomain["id"]}
      externals = for i <- 1..4_000, do: %{"id" => "external:#{i}", "source" => "subject:x"}

      document =
        ledger
        |> put_in(["nodes", "subdomain"], [dropped | others])
        |> update_in(["nodes", "subject"], &(subjects ++ &1))
        |> update_in(["nodes", "external"], &(externals ++ &1))

      bytes = Jason.encode!(document)
      assert byte_size(bytes) <= Document.max_bytes()

      # Kept, with what names the dropped node dropped too.
      {microseconds, result} = fastest(bytes)
      assert {:ok, %{document: kept}} = result
      assert kept["nodes"]["subject"] in [nil, []]
      assert kept["nodes"]["external"] in [nil, []]
      assert_within(microseconds)
    end

    test "one long key over many values, refused at a bound" do
      key = String.duplicate("k", 500_000)
      inner = "[" <> Enum.join(List.duplicate("0", 2000), ",") <> "]"
      bytes = ~s({"#{key}": [#{Enum.join(List.duplicate(inner, 100), ",")}]})

      assert_quick(bytes)
    end
  end

  # A refusal, in time; with `expected`, one reason matches it, so the read went as far as that.
  defp assert_quick(document, expected \\ nil) do
    bytes = if is_binary(document), do: document, else: Jason.encode!(document)
    assert byte_size(bytes) <= Document.max_bytes()

    {microseconds, result} = fastest(bytes)

    assert {:error, [_ | _] = reasons} = result

    if expected,
      do: assert(Enum.any?(reasons, &(&1 =~ expected)), "no reason matches: #{inspect(reasons)}")

    assert_within(microseconds)
  end

  defp assert_within(microseconds),
    do: assert(microseconds < @bound_ms * 1000, "took #{microseconds} µs, over #{@bound_ms} ms")

  # The fastest of three reads of `bytes`, with what it returned.
  defp fastest(bytes) do
    1..3
    |> Enum.map(fn _ -> :timer.tc(fn -> Document.read("ledger", bytes) end) end)
    |> Enum.min_by(&elem(&1, 0))
  end
end
