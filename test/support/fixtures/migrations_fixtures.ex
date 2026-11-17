defmodule Ehos.MigrationsFixtures do
  @moduledoc """
  Makes the test's database newer than this release, as a newer release's migration does while an
  upgrade rolls out (`Ehos.Repo.Migrations.newer?/0`). The row stays in the test's sandbox.
  """

  alias Ehos.Repo

  @doc "Applies a migration this release does not ship, of `version` or a unique one."
  @spec apply_unknown_migration(pos_integer() | nil) :: :ok
  def apply_unknown_migration(version \\ nil) do
    version = version || 99_990_000_000_000 + System.unique_integer([:positive])
    now = NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)
    {1, _rows} = Repo.insert_all("schema_migrations", [%{version: version, inserted_at: now}])
    :ok
  end
end
