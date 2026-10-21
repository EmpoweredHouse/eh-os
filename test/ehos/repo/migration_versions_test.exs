defmodule Ehos.Repo.MigrationVersionsTest do
  # #808: two pull requests, each green alone, merged migrations of the same version three times
  # (#544, #547, #806). Ecto then migrates no database with one pending, and a database with none
  # pending never runs one of the two. Neither pull request's own CI could see it; this fails on
  # `main`'s next run, and on any branch that merges `main`, a reused database's included.
  use ExUnit.Case, async: true

  @migrations "priv/repo/migrations"

  @tag evidence: "#808"
  test "no two migrations share a version, each a time to the second" do
    # The migrations, not the formatter's settings beside them.
    files = @migrations |> Path.join("*.exs") |> Path.wildcard() |> Enum.map(&Path.basename/1)
    assert files != []

    versions =
      for file <- files do
        named = Regex.run(~r/\A(\d{14})_[a-z0-9_]+\.exs\z/, file)

        assert named,
               "#{file} is not named <version>_<name>.exs, as mix ecto.gen.migration names it"

        [_, version] = named

        assert {:ok, _time} = NaiveDateTime.from_iso8601(timestamp(version)),
               "#{file}'s version is no time"

        version
      end

    shared = for {version, count} <- Enum.frequencies(versions), count > 1, do: version

    assert shared == [],
           "migrations share a version: " <>
             Enum.map_join(shared, ", ", fn version ->
               files |> Enum.filter(&String.starts_with?(&1, version)) |> Enum.join(" and ")
             end)
  end

  defp timestamp(<<date::binary-8, hours::binary-2, minutes::binary-2, seconds::binary-2>>),
    do:
      "#{date}T#{hours}:#{minutes}:#{seconds}"
      |> String.replace(~r/\A(\d{4})(\d{2})(\d{2})/, "\\1-\\2-\\3")
end
