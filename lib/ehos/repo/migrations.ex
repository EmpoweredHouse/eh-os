defmodule Ehos.Repo.Migrations do
  @moduledoc """
  Whether the database holds a migration this release does not ship: a newer release migrated it,
  so this release no longer knows what its rows mean.

  While an upgrade rolls the governance plane out, a pod of the new release migrates the database
  while a pod of the release before still serves. `Ehos.Audit.decide/5` asks `newer?/0` before
  each decision, so the old pod refuses to decide from then on.
  """

  import Ecto.Query

  alias Ehos.Repo

  @known_key {__MODULE__, :known}

  @doc """
  Whether a migration that this release does not ship is applied to the database. One query, on
  `schema_migrations`, a table of one row per migration.
  """
  @spec newer?() :: boolean()
  def newer? do
    known = known()

    # A set, not the newest version: a pull request merged late can ship a migration whose
    # version is older than the newest the release before shipped.
    "schema_migrations"
    |> where([m], m.version not in ^known)
    |> Repo.exists?()
  end

  @doc """
  The versions of the migrations this release ships, read from its `priv/repo/migrations` once
  per node, since a release's files do not change while it runs.
  """
  @spec known() :: [pos_integer()]
  def known do
    with nil <- :persistent_term.get(@known_key, nil) do
      known = read_known()
      :persistent_term.put(@known_key, known)
      known
    end
  end

  # As Ecto.Migrator names them. A release with none would find every database newer, and so
  # refuse every decision: EHOS ships its migrations in every release. `<version>_<name>.exs`,
  # the version an integer.
  defp read_known do
    Repo
    |> Ecto.Migrator.migrations_path()
    |> Path.join("*.exs")
    |> Path.wildcard()
    |> Enum.flat_map(&version/1)
    |> Enum.sort()
  end

  defp version(path) do
    case Integer.parse(Path.basename(path)) do
      {version, "_" <> _name} -> [version]
      _other -> []
    end
  end
end
