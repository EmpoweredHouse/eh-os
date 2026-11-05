defmodule Ehos.Dev.PublicSuffixesTest do
  use ExUnit.Case, async: true

  alias Ehos.Dev.PublicSuffixes

  doctest PublicSuffixes

  describe "rules/1" do
    test "reads each line's first word, and leaves out comments and blank lines" do
      text = "// ===BEGIN ICANN DOMAINS===\n\nuk\nco.uk // a trailing note\n  \n*.kawasaki.jp\n"
      assert PublicSuffixes.rules(text) == ["uk", "co.uk", "*.kawasaki.jp"]
    end

    test "writes a Unicode label as its A-label, in a wildcard and an exception too" do
      assert PublicSuffixes.rules("*.公司.cn\n!aéroport.ci\n") ==
               ["*.xn--55qx5d.cn", "!xn--aroport-bya.ci"]
    end
  end

  # The chart reads it line by line: a header of comments, then rules a domain can be compared
  # with as they are.
  test "the chart's copy holds rules in the form the chart compares a domain with" do
    [_header | _rules] =
      lines =
      Ehos.Dev.path(PublicSuffixes.file_path()) |> File.read!() |> String.split("\n", trim: true)

    {header, rules} = Enum.split_while(lines, &String.starts_with?(&1, "#"))

    assert length(header) == 4
    assert "co.uk" in rules and "github.io" in rules

    assert Enum.all?(rules, &(&1 =~ ~r/\A!?(\*\.)?[a-z0-9-]+(\.[a-z0-9-]+)*\z/)),
           "a rule is not an A-label"
  end
end
