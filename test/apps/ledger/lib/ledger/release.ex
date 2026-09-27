defmodule Ledger.Release do
  @moduledoc """
  Runs the migrations from the release, before the application starts:
  `bin/ledger eval "Ledger.Release.migrate()"`.

  CloudNativePG can publish the database's secret before its primary accepts connections, so the
  migrations first wait until the database answers, every two seconds for up to three minutes,
  as `Ehos.Release.migrate/0` does, then fail with the last error.
  """

  @attempts 90
  @interval 2_000

  def migrate do
    Application.load(:ledger)

    for repo <- Application.fetch_env!(:ledger, :ecto_repos) do
      {:ok, _, _} =
        Ecto.Migrator.with_repo(repo, fn repo ->
          :ok = await(repo, @attempts)
          Ecto.Migrator.run(repo, :up, all: true)
        end)
    end

    :ok
  end

  defp await(repo, attempts) do
    case answers?(repo) do
      :ok ->
        :ok

      {:error, reason} when attempts > 1 ->
        IO.puts("The database is not ready yet: #{reason}")
        Process.sleep(@interval)
        await(repo, attempts - 1)

      {:error, reason} ->
        raise "the database did not become ready: #{reason}"
    end
  end

  defp answers?(repo) do
    repo.query!("SELECT 1", [], timeout: 2_000)
    :ok
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] -> {:error, Exception.message(error)}
  end
end
