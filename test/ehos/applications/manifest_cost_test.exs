defmodule Ehos.Applications.ManifestCostTest do
  # Not async: the VM's CPU time is measured, which tests running beside it would add to.
  use ExUnit.Case, async: false

  alias Ehos.Applications.Manifest

  # Documents that ask for the most checks of a role's capabilities against those declared: six
  # roles each naming every capability. One of 6,000 capabilities is eight times one of 750, so
  # in linear time it costs about as much as eight of the small one. Checked against a list of
  # the declared, it cost 4.2 to 4.8 times as much; against a set, 1.0 to 1.7. CPU time does not
  # grow while other programs take turns on a core, as wall time does, but it does on a slower
  # core, which a machine with two kinds can move the VM to. So each large measurement is taken
  # right after its small one, on the same kind of core, and the best of five pairs counts.
  @most_times_eight_small 2.5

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

  # The CPU time `run` takes, in milliseconds.
  defp cpu_ms(run) do
    {before, _} = :erlang.statistics(:runtime)
    run.()
    {later, _} = :erlang.statistics(:runtime)
    later - before
  end

  test "a manifest eight times as large costs about as much as eight small ones to validate" do
    small = document(750)
    large = document(6_000)

    pairs =
      for _ <- 1..5 do
        eight_small = cpu_ms(fn -> for _ <- 1..8, do: {:ok, _} = Manifest.parse(small) end)
        one_large = cpu_ms(fn -> {:ok, _} = Manifest.parse(large) end)
        {one_large / max(eight_small, 1), one_large, eight_small}
      end

    {ratio, one_large, eight_small} = Enum.min(pairs)

    assert ratio < @most_times_eight_small,
           "#{one_large} ms of CPU for 6,000 capabilities, #{eight_small} ms for 750 eight times"
  end
end
