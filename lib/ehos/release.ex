defmodule Ehos.Release do
  @moduledoc """
  Database tasks run from a release, where Mix is not available.

      $ bin/migrate                                    # what the cluster runs before start
      $ bin/ehos eval "Ehos.Release.rollback(Ehos.Repo, 20260923000000)"

  Both run in the governance role (`EHOS_ROLE=governance`), the only one with a database (D-26).
  """

  require Logger

  alias Ehos.Health.Database

  @app :ehos

  # How long migrations wait for a database that does not answer yet: a new CloudNativePG cluster
  # takes a minute or two to accept connections (D-29). Each attempt takes at most @wait_check ms
  # plus @wait_interval ms, so the wait is at most 60 * 3 s = three minutes.
  @wait_attempts 60
  @wait_check 1_000
  @wait_interval 2_000

  @doc """
  Runs every pending migration for every repository.

  It first waits, for up to three minutes, until the database answers, so an init container that
  starts beside a new database waits for it instead of crashing into the kubelet's back-off.
  """
  @spec migrate() :: :ok
  def migrate do
    :ok = load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &migrate_when_ready/1)
    end

    :ok
  end

  defp migrate_when_ready(repo) do
    # Bounded as a whole: a query's own timeout does not cover the wait for a connection, which
    # with no database took about four seconds per attempt, not one.
    :ok =
      await(
        fn -> Database.check("SELECT 1", @wait_check, repo) end,
        @wait_attempts,
        @wait_interval
      )

    Ecto.Migrator.run(repo, :up, all: true)
  end

  @doc false
  # Calls `check` until it returns :ok, up to `attempts` times `interval` ms apart; raises with
  # the last reason when it never does.
  @spec await((-> :ok | {:error, String.t()}), pos_integer(), non_neg_integer()) :: :ok
  def await(check, attempts, interval) do
    case check.() do
      :ok ->
        :ok

      {:error, reason} when attempts > 1 ->
        Logger.info("waiting for the database: #{reason}")
        Process.sleep(interval)
        await(check, attempts - 1, interval)

      {:error, reason} ->
        raise "the database did not answer in time: #{reason}"
    end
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
