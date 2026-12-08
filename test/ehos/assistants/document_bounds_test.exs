defmodule Ehos.Assistants.DocumentBoundsTest do
  # D-214's Confirmation, for how long the worst assistant document its bounds let through takes to
  # read (#2050), as D-123's graph documents are timed. Not async, so a run times
  # `Document.read/2`, not the modules beside it on a busy runner; and the fastest of three runs is
  # taken, so a pause of the collector or the scheduler is not counted either.
  use ExUnit.Case, async: false

  import Ehos.AssistantFixtures

  alias Ehos.Assistants.Document
  alias Ehos.Landscape.Document, as: GraphDocument

  @moduletag evidence: "D-214"

  # The longest a read of the worst document may take, alone. On a laptop the worst, refused in
  # every field, takes about 400 ms; it took 2.2 s while every failure JSV found was formatted.
  @bound_ms 1_000

  setup do
    # The first read builds the schema's validators.
    Document.read(
      bytes([{"library.find_book", "query"}]),
      offering([{"library.find_book", "query"}])
    )

    :ok
  end

  # Each fills the document to its size with capabilities of as many fields as one may hold: what
  # JSV checks costs in proportion to the fields, and its account of what is wrong to the errors.
  describe "the worst documents the bounds let through" do
    test "flat fields, every one valid, are kept" do
      {microseconds, result} = fastest(filled(fn _n -> %{"type" => "string"} end, 1))

      assert {:ok, _kept} = result
      assert_within(microseconds)
    end

    test "fields nested as deep as they may be, every one valid, are kept" do
      deep =
        Enum.reduce(1..(Document.max_nesting() - 1), %{"type" => "string"}, fn _level, inner ->
          %{"type" => "array", "items" => inner}
        end)

      {microseconds, result} = fastest(filled(fn _n -> deep end, Document.max_nesting()))

      assert {:ok, _kept} = result
      assert_within(microseconds)
    end

    test "flat fields, every one wrong in each of its keys, are refused" do
      wrong = %{"type" => "text", "title" => 1, "minLength" => -1, "format" => "x"}
      {microseconds, result} = fastest(filled(fn _n -> wrong end, 1))

      assert {:error, reasons} = result
      assert length(reasons) == Document.max_reasons()
      assert_within(microseconds)
    end

    test "fields of two branches each, both wrong, are refused" do
      branches = %{"anyOf" => [%{"type" => "text"}, %{"type" => "number"}]}
      {microseconds, result} = fastest(filled(fn _n -> branches end, 3))

      assert {:error, [_ | _]} = result
      assert_within(microseconds)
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

  defp assert_within(microseconds),
    do: assert(microseconds < @bound_ms * 1000, "took #{microseconds} µs, over #{@bound_ms} ms")

  # The fastest of three reads, with what it returned.
  defp fastest({bytes, manifest}) do
    1..3
    |> Enum.map(fn _ -> :timer.tc(fn -> Document.read(bytes, manifest) end) end)
    |> Enum.min_by(&elem(&1, 0))
  end
end
