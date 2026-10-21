defmodule Ehos.Repo.MigrationVersionsTest do
  # Two migrations of one version stop a database with any migration pending from migrating, a
  # fresh one included: Ecto refuses them all. A database with none pending, as a developer's or a
  # session's test database often is, migrates on and silently never runs one of the two; this
  # says so there too. Two pull requests that each pass alone still meet only on main: it happened
  # twice on 16 October 2026 (#544, #547) and again on 21 October, 20261021090000.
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
