defmodule Ehos.Release do
  @moduledoc """
  Database tasks run from a release, where Mix is not available.

      $ bin/migrate                                    # what the cluster runs before start
      $ bin/ehos eval "Ehos.Release.rollback(Ehos.Repo, 20260923000000)"

  Both run in the governance role (`EHOS_ROLE=governance`), the only one with a database (D-26).
  """

  @app :ehos

  @doc "Runs every pending migration for every repository."
  @spec migrate() :: :ok
  def migrate do
    :ok = load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end

    :ok
  end

  @doc "Rolls `repo` back to, and including, migration `version`."
  @spec rollback(module(), integer()) :: :ok
  def rollback(repo, version) do
    :ok = load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
    :ok
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  # Fails loudly: a release task that cannot load the application must not carry on.
  defp load_app do
    # Many platforms require SSL when connecting to the database.
    {:ok, _started} = Application.ensure_all_started(:ssl)
    :ok = Application.ensure_loaded(@app)
    governance!()
  end

  # In any other role runtime.exs configures no database, and the repository would try a default
  # one and fail with an error about the connection rather than the role.
  defp governance! do
    case Application.fetch_env!(@app, :role) do
      :governance ->
        :ok

      role ->
        raise "database tasks run in the governance role, but this node runs as #{role}; " <>
                "set EHOS_ROLE=governance"
    end
  end
end
