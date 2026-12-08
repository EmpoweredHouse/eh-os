defmodule Ehos.Assistants.DocumentBoundsTest do
  # D-214's Confirmation, for how much work the worst assistant document its bounds let through
  # takes to read (#2050). The work is counted in the reductions of the process that reads it, not
  # timed as D-123's graph documents are: a reduction counts the same on a busy machine, where the
  # time of one read here varied tenfold.
  use ExUnit.Case, async: true

  import Ehos.AssistantFixtures

  alias Ehos.Assistants.Document
  alias Ehos.Landscape.Document, as: GraphDocument

  @moduletag evidence: "D-214"

  # The most work a read of the worst document may take. The worst, valid in every field, takes
  # about 48 million, 150 ms alone on a laptop. One wrong in every field took 140 million, 2.2 s,
  # while every failure JSV found was formatted; it takes 29 million.
  @most_reductions 60_000_000

  setup do
    # The first read loads the modules a read calls, which is not the read's work.
    Document.read(
      bytes([{"library.find_book", "query"}]),
      offering([{"library.find_book", "query"}])
    )

    :ok
  end

  # Each fills the document to D-123's bounds with capabilities of as many fields as one may hold:
  # what JSV checks costs in proportion to the fields, and its account of what is wrong to the
  # failures it finds.
  describe "the worst documents the bounds let through" do
    test "flat fields, every one valid, are kept" do
      {reductions, result} = counted(filled(fn _n -> %{"type" => "string"} end, 1))

      assert {:ok, _kept} = result
      assert_within(reductions)
    end

    test "fields nested as deep as they may be, every one valid, are kept" do
      deep =
        Enum.reduce(1..(Document.max_nesting() - 1), %{"type" => "string"}, fn _level, inner ->
          %{"type" => "array", "items" => inner}
        end)

      {reductions, result} = counted(filled(fn _n -> deep end, Document.max_nesting()))

      assert {:ok, _kept} = result
      assert_within(reductions)
    end

    test "flat fields, every one wrong in each of its keys, are refused" do
      wrong = %{"type" => "text", "title" => 1, "minLength" => -1, "format" => "x"}
      {reductions, result} = counted(filled(fn _n -> wrong end, 1))

      assert {:error, reasons} = result
      assert length(reasons) == Document.max_reasons()
      assert_within(reductions)
    end

    test "fields wrong in each of their keys, one level down, are refused" do
      wrong = %{"type" => "text", "title" => 1, "minLength" => -1, "format" => "x"}
      inner = Map.new(1..(Document.max_fields() - 1), &{"g#{&1}", wrong})
      {reductions, result} = counted(filled(fn _n -> object(inner) end, Document.max_fields()))

      assert {:error, reasons} = result
      assert length(reasons) == Document.max_reasons()
      assert_within(reductions)
    end

    # Each field's contract type is an anyOf, whose branches JSV would each say wrong at every
    # member.
    test "contract types of enums as long as a list may be, every member wrong, are refused" do
      members = List.duplicate(1, div(GraphDocument.max_items(), 2))
      field = %{"type" => "string", "x-ehos-contract-type" => %{"enum" => members}}
      fields = div(Document.max_bytes(), byte_size(Jason.encode!(field)) + 8)
      input = object(Map.new(1..fields, &{"f#{&1}", field}))

      document =
        put_in(
          document([{"library.q1", "record"}]),
          ["capabilities", Access.at(0), "input"],
          input
        )

      bytes = Jason.encode!(document)
      assert byte_size(bytes) <= Document.max_bytes()

      {reductions, result} = counted({bytes, offering([{"library.q1", "record"}])})

      assert {:error, reasons} = result
      assert length(reasons) == Document.max_reasons()

      assert Enum.all?(
               reasons,
               &(&1 =~
                   ~r"^assistant document: /capabilities/0/input/properties/f\d+/x-ehos-contract-type: value did not conform to any of the given schemas$")
             )

      assert_within(reductions)
    end

    test "fields of two branches each, both wrong, are refused" do
      branches = %{"anyOf" => [%{"type" => "text"}, %{"type" => "number"}]}
      {reductions, result} = counted(filled(fn _n -> branches end, 3))

      assert {:error, reasons} = result
      assert length(reasons) == Document.max_reasons()

      assert Enum.all?(
               reasons,
               &(&1 =~
                   ~r"^assistant document: /capabilities/\d+/input/properties/f\d+/anyOf/[01]/type: must be string or integer or boolean or array or object or null$")
             )

      assert_within(reductions)
    end
  end

  # As many capabilities as D-123's bounds let through, each of as many fields as one may hold,
  # each `field` counting `per` fields.
  defp filled(field, per) do
    input = Map.new(1..div(Document.max_fields(), per), &{"f#{&1}", field.(&1)})
    entry = &Map.put(capability({"library.q#{&1}", "record"}), "input", object(input))

    of = fn count ->
      names = for n <- 1..count, do: {"library.q#{n}", "record"}
      document = %{document(names) | "capabilities" => Enum.map(1..count, entry)}
      {document, names}
    end

    fits? = fn count ->
      {document, _names} = of.(count)

      byte_size(Jason.encode!(document)) <= Document.max_bytes() and
        containers([document]) <= GraphDocument.max_values()
    end

    {document, names} = of.(most(1, Document.max_capabilities(), fits?))
    {Jason.encode!(document), offering(names)}
  end

  # The largest n in low..high for which `fits?` holds, by halving; it holds for low.
  defp most(low, high, _fits?) when low >= high, do: low

  defp most(low, high, fits?) do
    middle = div(low + high + 1, 2)
    if fits?.(middle), do: most(middle, high, fits?), else: most(low, middle - 1, fits?)
  end

  # The lists and objects in all, as D-123 counts them.
  defp containers([]), do: 0
  defp containers([%{} = map | rest]), do: 1 + containers(Map.values(map) ++ rest)
  defp containers([list | rest]) when is_list(list), do: 1 + containers(list ++ rest)
  defp containers([_scalar | rest]), do: containers(rest)

  defp assert_within(reductions),
    do:
      assert(
        reductions < @most_reductions,
        "took #{reductions} reductions, over #{@most_reductions}"
      )

  # The reductions one read takes in this process, with what it returned.
  defp counted({bytes, manifest}) do
    {:reductions, before} = Process.info(self(), :reductions)
    result = Document.read(bytes, manifest)
    {:reductions, later} = Process.info(self(), :reductions)
    {later - before, result}
  end
end
