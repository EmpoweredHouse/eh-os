defmodule Ehos.Repo.MigrationsTest do
  # #1593: while an upgrade rolls out, a pod of the release before serves a database a newer
  # release migrated. It knows so by a migration it does not ship.
  use Ehos.DataCase, async: true

  import Ehos.MigrationsFixtures

  alias Ehos.Repo
  alias Ehos.Repo.Migrations

  test "knows every migration this release ships, by its version" do
    shipped =
      Repo
      |> Ecto.Migrator.migrations_path()
      |> Path.join("*.exs")
      |> Path.wildcard()
      |> Enum.map(&(&1 |> Path.basename() |> String.split("_", parts: 2) |> hd()))
      |> Enum.map(&String.to_integer/1)
      |> Enum.sort()

    assert shipped != []
    assert Migrations.known() == shipped
  end

  test "a database this release migrated is not newer" do
    applied = Repo.all(from m in "schema_migrations", select: m.version)

    refute Migrations.newer?(),
           "the test database holds migrations this checkout does not ship, " <>
             "#{inspect(applied -- Migrations.known())}: another branch migrated it. " <>
             "Give each checkout its own MIX_TEST_PARTITION, or run MIX_ENV=test mix ecto.reset"
  end

  test "a database that holds a migration this release does not ship is newer" do
    apply_unknown_migration()

    assert Migrations.newer?()
  end

  test "a migration older than this release's newest, but not shipped, is newer too" do
    # A pull request merged late can ship a migration older than the release before's newest.
    apply_unknown_migration(19_700_101_000_000 + System.unique_integer([:positive]))

    assert Migrations.newer?()
  end
end
