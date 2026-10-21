defmodule Ehos.Repo.MigrationVersionsTest do
  # #808: two pull requests, each green alone, merged migrations of the same version three times
  # (#544, #547, #806). On a fresh database `ecto.migrate` refuses them, so CI's next run of `main`
  # fails before any test. A database that ran one of the two before migrates on and never runs the
  # other, silently: a developer's, reused from run to run. This fails there too, naming both files.
  use ExUnit.Case, async: true

  @tag evidence: "#808"
  test "no two migrations share a version or a name, each named <time>_<name>.exs" do
    # As Ecto finds them, not the formatter's settings beside them.
    files =
      Ehos.Repo
      |> Ecto.Migrator.migrations_path()
      |> Path.join("**/*.{ex,exs}")
      |> Path.wildcard()
      |> Enum.map(&Path.basename/1)

    assert files != []

    parts =
      for file <- files do
        named = Regex.run(~r/\A(\d{14})_([a-z0-9_]+)\.exs\z/, file, capture: :all_but_first)

        assert named,
               "#{file} is not named <version>_<name>.exs, as mix ecto.gen.migration names it"

        [version, name] = named
        assert time?(version), "#{file}'s version is no time"
        {file, version, name}
      end

    for {part, index} <- [version: 1, name: 2] do
      shared =
        parts
        |> Enum.group_by(&elem(&1, index), &elem(&1, 0))
        |> Enum.filter(fn {_key, files} -> length(files) > 1 end)

      assert shared == [],
             "migrations share a #{part}: " <>
               Enum.map_join(shared, "; ", fn {_key, files} -> Enum.join(files, " and ") end)
    end
  end

  defp time?(version) do
    <<year::binary-4, month::binary-2, day::binary-2, hour::binary-2, minute::binary-2,
      second::binary-2>> = version

    numbers = Enum.map([year, month, day, hour, minute, second], &String.to_integer/1)
    match?({:ok, _time}, apply(NaiveDateTime, :new, numbers))
  end
end
