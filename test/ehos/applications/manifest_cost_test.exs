defmodule Ehos.Applications.ManifestCostTest do
  # Not async: the test compares two times, which the rest of the suite beside it would disturb.
  use ExUnit.Case, async: false

  alias Ehos.Applications.Manifest

  # Documents that ask for the most checks of a role's capabilities against those declared: six
  # roles each naming every capability. Eight times the capabilities is eight times the document.
  # Checked against a list of the declared, validating it took 35 to 40 times as long; against a
  # set, 12 to 16, and up to a fifth more on a busy machine. The bound sits between the two.
  @most_times_as_long 24

  defp document(capabilities) do
    capabilities =
      for i <- 1..capabilities,
          do: %{"name" => "t.c#{i}", "command" => "c#{i}", "label" => "C", "principals" => ["h"]}

    names = Enum.map(capabilities, & &1["name"])
    roles = for r <- 1..6, do: %{"name" => "t.r#{r}", "label" => "R", "capabilities" => names}

    Jason.encode!(%{
      "schema" => "ehos.manifest/v1",
      "application" => "t",
      "capabilities" => capabilities,
      "roles" => roles
    })
  end

  defp fastest(document) do
    Enum.min(
      for _ <- 1..3 do
        {microseconds, {:ok, _}} = :timer.tc(fn -> Manifest.parse(document) end)
        microseconds
      end
    )
  end

  test "a manifest eight times as large takes not much more than eight times as long to validate" do
    small = fastest(document(750))
    large = fastest(document(6_000))

    assert large < small * @most_times_as_long,
           "#{div(large, 1000)} ms for 6,000 capabilities, #{div(small, 1000)} ms for 750"
  end
end
