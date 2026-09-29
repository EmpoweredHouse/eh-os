defmodule Ehos.Applications.ManifestCostTest do
  # Not async: the bound below is on time, and has to hold without the rest of the suite beside it.
  use ExUnit.Case, async: false

  alias Ehos.Applications.Manifest

  # The document that asks for the most checks of a role's capabilities against those declared:
  # 6,000 declared, each named by six roles, 750 KB. Each check against a list of the declared
  # took over 500 ms for it; against a set, about 50. The bound sits between the two, with room
  # on both sides for a slower machine.
  @bound_ms 400

  test "a manifest near the largest is validated in time linear in its size" do
    capabilities =
      for i <- 1..6_000,
          do: %{"name" => "t.c#{i}", "command" => "c#{i}", "label" => "C", "principals" => ["h"]}

    names = Enum.map(capabilities, & &1["name"])
    roles = for r <- 1..6, do: %{"name" => "t.r#{r}", "label" => "R", "capabilities" => names}

    document =
      Jason.encode!(%{
        "schema" => "ehos.manifest/v1",
        "application" => "t",
        "capabilities" => capabilities,
        "roles" => roles
      })

    fastest =
      Enum.min(
        for _ <- 1..3 do
          {microseconds, {:ok, _}} = :timer.tc(fn -> Manifest.parse(document) end)
          div(microseconds, 1000)
        end
      )

    assert fastest < @bound_ms, "the manifest took #{fastest} ms, more than #{@bound_ms}"
  end
end
