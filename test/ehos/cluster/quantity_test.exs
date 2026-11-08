defmodule Ehos.Cluster.QuantityTest do
  # D-90: the metrics API, the nodes and the quotas give CPU and memory as Kubernetes quantities.
  use ExUnit.Case, async: true

  alias Ehos.Cluster.Quantity

  doctest Quantity

  test "reads CPU in millicores, whatever the suffix" do
    for {text, millicores} <- [
          {"2", 2000},
          {"14", 14_000},
          {"100m", 100},
          {"0.5", 500},
          {".25", 250},
          {"299373016n", 299},
          {"5815420n", 6},
          {"1500u", 2},
          {"1e3", 1_000_000},
          {"1e15", 1_000_000_000_000_000_000},
          {"2E-3", 2},
          {"+1", 1000}
        ] do
      assert Quantity.millicores(text) == {:ok, millicores}, text
    end
  end

  test "reads memory in bytes, binary and decimal" do
    for {text, bytes} <- [
          {"4752292Ki", 4_866_347_008},
          {"4Gi", 4_294_967_296},
          {"512Mi", 536_870_912},
          {"8024876Ki", 8_217_473_024},
          {"1k", 1000},
          {"1M", 1_000_000},
          {"1027045121038", 1_027_045_121_038},
          {"1E", 1_000_000_000_000_000_000},
          {"0", 0}
        ] do
      assert Quantity.bytes(text) == {:ok, bytes}, text
    end
  end

  test "counts pods" do
    assert Quantity.count("20") == {:ok, 20}
  end

  test "refuses what is not a quantity" do
    for text <- ["", "Gi", "1 Gi", "1GiB", "1x", "1e", "1e1234", "--1", "1.2.3", nil, 4, "1Gi\n"] do
      assert Quantity.bytes(text) == :error, inspect(text)
    end

    assert Quantity.bytes(String.duplicate("1", 65)) == :error
  end

  # Neither raises nor makes a number no page can print: one odd value from the API server must not
  # fail a reading (#349's review).
  test "refuses a quantity past Kubernetes' own range, or with more digits than it keeps" do
    for text <- [
          String.duplicate("1", 40),
          "1." <> String.duplicate("1", 39),
          "9e999",
          "1e99",
          "16Ei",
          "9223372036854775808"
        ] do
      assert Quantity.bytes(text) == :error, text
    end

    assert Quantity.bytes("9223372036854775807") == {:ok, 9_223_372_036_854_775_807}
    assert Quantity.bytes("7Ei") == {:ok, 7 * Integer.pow(2, 60)}
    assert Quantity.millicores("0.000000001") == {:ok, 0}
  end

  # #1021: exactly, for holding one bound to another.
  test "reads a quantity exactly, and only one small enough to read as millicores" do
    assert Quantity.exact("2.0004") == {:ok, Decimal.new("2.0004")}
    assert {:ok, exact} = Quantity.exact("1Gi")
    assert Decimal.equal?(exact, 1_073_741_824)
    assert {:ok, exact} = Quantity.exact("250m")
    assert Decimal.equal?(exact, Decimal.new("0.25"))
    assert Quantity.exact("lots") == :error
    assert Quantity.exact(nil) == :error
    assert Quantity.exact("9Ei") == :error
  end

  # #1021: a rounding of one's own, for what a pod takes and what a quota holds.
  test "rounds as asked, by suffix and exponent alike" do
    assert Quantity.millicores("1500u", :floor) == {:ok, 1}
    assert Quantity.millicores("1500u", :ceiling) == {:ok, 2}
    assert Quantity.millicores("1e-4", :ceiling) == {:ok, 1}
    assert Quantity.millicores("1e-4", :floor) == {:ok, 0}
    assert Quantity.bytes("1.5", :floor) == {:ok, 1}
    assert Quantity.bytes("0.5Ki", :ceiling) == {:ok, 512}
    assert Quantity.count("2.1", :ceiling) == {:ok, 3}
    assert Quantity.millicores("250m") == Quantity.millicores("250m", :half_up)
  end
end
