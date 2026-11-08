defmodule Ehos.Cluster.QuotaPropertiesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Ehos.Cluster.{Quantity, Quota}

  @moduletag evidence: "D-143"

  # The keys a ceiling bounds, as the chart's ephemeral ceiling names them.
  @keys ~w(pods services requests.cpu requests.memory limits.memory requests.ephemeral-storage)

  # A unit and how many of the base unit one of it is, as Kubernetes writes them.
  @units [{"", 1}, {"k", 1_000}, {"M", 1_000_000}, {"Ki", 1_024}, {"Mi", 1_048_576}]

  describe "a quantity" do
    property "is read, or refused as :error, whatever its text" do
      check all text <- one_of([string(:printable), binary(), quantity_like()]) do
        for read <- [&Quantity.millicores/1, &Quantity.bytes/1, &Quantity.count/1] do
          assert read.(text) == :error or
                   match?({:ok, amount} when is_integer(amount), read.(text))
        end

        assert Quantity.exact(text) == :error or match?({:ok, %Decimal{}}, Quantity.exact(text))
      end
    end

    property "in a unit is the number times the unit, exactly" do
      check all number <- integer(0..1_000_000), {unit, size} <- member_of(@units) do
        assert Quantity.exact("#{number}#{unit}") ==
                 {:ok, Decimal.normalize(Decimal.new(number * size))}

        assert Quantity.bytes("#{number}#{unit}") == {:ok, number * size}
      end
    end

    property "in millicores is a thousandth of a core" do
      check all millicores <- integer(0..10_000_000) do
        assert Quantity.millicores("#{millicores}m") == {:ok, millicores}

        assert Quantity.exact("#{millicores}m") ==
                 {:ok, Decimal.normalize(Decimal.div(millicores, 1_000))}
      end
    end
  end

  describe "a quota held to a ceiling" do
    property "within the ceiling on every key, in any unit, is taken" do
      check all ceiling <- ceiling(), quota <- quota_within(ceiling) do
        assert Quota.check(quota, ceiling) == :ok
      end
    end

    # #1021: a fraction of the base unit above a bound is above it, which rounding to whole units
    # would let through.
    property "above the ceiling on one key, by the smallest step, is refused naming that key" do
      check all ceiling <- ceiling(),
                quota <- quota_within(ceiling),
                key <- member_of(Map.keys(ceiling)) do
        above = Map.put(quota, key, "#{bytes(ceiling[key])}.000000001")

        assert Quota.check(above, ceiling) ==
                 {:error, "#{key} is more than the ceiling's #{ceiling[key]}"}
      end
    end

    property "naming a key the ceiling does not name is refused" do
      check all ceiling <- ceiling(), quota <- quota_within(ceiling) do
        assert Quota.check(Map.put(quota, "configmaps", "1"), ceiling) ==
                 {:error, "configmaps is not a key the ceiling names"}
      end
    end

    # What reaches it is decoded JSON: an EhosEnvironment's spec, a template's or a form's quota.
    property "is checked, or refused with a sentence, whatever JSON it is" do
      check all quota <- json(), ceiling <- ceiling() do
        assert Quota.check(quota, ceiling) == :ok or
                 match?({:error, sentence} when is_binary(sentence), Quota.check(quota, ceiling))
      end
    end

    property "clamped is within the ceiling, keeps what was within it, and says what it lowered" do
      check all ceiling <- ceiling(), quota <- any_quota(ceiling) do
        {clamped, said} = Quota.clamped(quota, ceiling)

        above = for {key, value} <- quota, bytes(value) > bytes(ceiling[key]), do: key

        assert Quota.check(clamped, ceiling) == :ok
        assert Map.drop(clamped, above) == Map.drop(quota, above)
        assert Map.take(clamped, above) == Map.take(ceiling, above)

        assert said ==
                 for(
                   key <- Enum.sort(above),
                   do: "#{key} #{quota[key]} is held to the ceiling's #{ceiling[key]}"
                 )

        assert Quota.clamped(clamped, ceiling) == {clamped, []}
      end
    end

    property "filled is within the ceiling" do
      check all ceiling <- ceiling(), quota <- quota_within(ceiling) do
        assert Quota.check(Quota.filled(quota, ceiling), ceiling) == :ok
      end
    end
  end

  describe "limits" do
    property "are checked, or refused with a sentence, whatever JSON they are" do
      check all limits <- one_of([json(), list_of(limits_item(), max_length: 3)]),
                ceiling <- ceiling() do
        assert Quota.check_limits(limits, ceiling) == :ok or
                 match?(
                   {:error, sentence} when is_binary(sentence),
                   Quota.check_limits(limits, ceiling)
                 )
      end
    end

    # What the operator applies once it has clamped a quota: limits the governance plane took, held
    # to that quota, are within it. Only a default the quota needs and the limits never gave is
    # left, which no lowering can add.
    property "taken, then held to a quota, are within it" do
      check all limits <- list_of(limits_item(), min_length: 1, max_length: 3),
                quota <- ceiling() do
        assert Quota.check_limits(limits, %{}) == :ok

        {held, _said} = Quota.clamped_limits(limits, quota)

        assert Quota.check_limits(held, quota) == :ok or
                 match?({:error, "give no default for " <> _key}, Quota.check_limits(held, quota))
      end
    end
  end

  # A ceiling on some of the keys, each a whole number of a unit.
  defp ceiling do
    gen all keys <- filter(sublist(@keys), &(&1 != [])),
            values <- list_of(quantity(), length: length(keys)) do
      keys |> Enum.zip(values) |> Map.new(fn {key, {text, _bytes}} -> {key, text} end)
    end
  end

  # Some of the ceiling's keys, each at most the ceiling's, written in bytes or in its unit.
  defp quota_within(ceiling) do
    gen all keys <- sublist(Map.keys(ceiling)),
            fractions <- list_of(float(min: 0.0, max: 1.0), length: length(keys)),
            in_bytes <- list_of(boolean(), length: length(keys)) do
      [keys, fractions, in_bytes]
      |> Enum.zip()
      |> Map.new(fn {key, fraction, in_bytes?} ->
        {key, within(ceiling[key], fraction, in_bytes?)}
      end)
    end
  end

  # Some of the ceiling's keys, each anything from nothing to twice the ceiling's.
  defp any_quota(ceiling) do
    gen all keys <- sublist(Map.keys(ceiling)),
            factors <- list_of(float(min: 0.0, max: 2.0), length: length(keys)) do
      keys
      |> Enum.zip(factors)
      |> Map.new(fn {key, factor} -> {key, "#{floor(bytes(ceiling[key]) * factor)}"} end)
    end
  end

  defp within(text, fraction, true), do: "#{floor(bytes(text) * fraction)}"

  defp within(text, fraction, false) do
    {number, unit} = Integer.parse(text)
    "#{floor(number * fraction)}#{unit}"
  end

  defp quantity do
    gen all number <- integer(0..100_000), {unit, size} <- member_of(@units) do
      {"#{number}#{unit}", number * size}
    end
  end

  # Text close to a quantity's grammar, so the generated cases reach past its first character.
  defp quantity_like do
    gen all sign <- member_of(["", "+", "-"]),
            digits <- string(?0..?9, max_length: 25),
            fraction <- one_of([constant(""), map(string(?0..?9, max_length: 12), &("." <> &1))]),
            suffix <-
              member_of([
                "",
                "m",
                "n",
                "u",
                "k",
                "M",
                "G",
                "T",
                "P",
                "E",
                "Ki",
                "Ei",
                "e3",
                "E-2",
                "e99",
                "x"
              ]) do
      sign <> digits <> fraction <> suffix
    end
  end

  # An item of the chart's shape: some kinds, each naming some resources, each a quantity.
  # An item of the chart's shape, as the API server takes one: for each resource it names, some of
  # the kinds, in order, `min` ≤ `defaultRequest` ≤ `default` ≤ `max`.
  defp limits_item do
    gen all names <- sublist(~w(memory ephemeral-storage)),
            given <- list_of(ordered_kinds(), length: length(names)) do
      names
      |> Enum.zip(given)
      |> Enum.flat_map(fn {name, kinds} -> for {kind, text} <- kinds, do: {kind, name, text} end)
      |> Enum.reduce(%{"type" => "Container"}, fn {kind, name, text}, item ->
        Map.update(item, kind, %{name => text}, &Map.put(&1, name, text))
      end)
    end
  end

  # Some of `min`, `defaultRequest`, `default` and `max`, each a quantity, in that order of size.
  defp ordered_kinds do
    gen all kinds <- sublist(~w(min defaultRequest default max)),
            values <- list_of(quantity(), length: length(kinds)) do
      values = values |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
      Enum.zip(kinds, values)
    end
  end

  defp json do
    leaf =
      one_of([string(:printable), integer(), float(), boolean(), constant(nil), quantity_like()])

    tree(leaf, fn json ->
      one_of([
        list_of(json, max_length: 4),
        map_of(one_of([string(:printable), member_of(@keys)]), json, max_length: 4)
      ])
    end)
  end

  defp sublist(list) do
    gen all keep <- list_of(boolean(), length: length(list)) do
      for {item, true} <- Enum.zip(list, keep), do: item
    end
  end

  defp bytes(text) do
    {:ok, bytes} = Quantity.bytes(text)
    bytes
  end
end
