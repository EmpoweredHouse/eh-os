defmodule Ehos.Repo.MigrationVersionsTest do
  # Two migrations of one version stop every database from migrating: Ecto refuses them all,
  # a fresh one included. It happened twice on 16 October 2026 (#544, #547) and again on
  # 21 October, when two tracks each merged a migration as 20261021090000.
  use ExUnit.Case, async: true

  @migrations Path.expand("../../../priv/repo/migrations", __DIR__)

  test "no two migrations share a version" do
    versions =
      @migrations
      |> File.ls!()
      |> Enum.filter(&String.ends_with?(&1, ".exs"))
      |> Enum.map(&(&1 |> String.split("_", parts: 2) |> hd()))

    duplicated = versions |> Enum.frequencies() |> Enum.filter(fn {_v, n} -> n > 1 end)
    assert duplicated == [], "migration versions used twice: #{inspect(duplicated)}"
  end
end
