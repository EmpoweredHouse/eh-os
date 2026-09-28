defmodule Ledger.Release do
  @moduledoc """
  Runs the migrations from the release, before the application starts:
  `bin/ledger eval "Ledger.Release.migrate()"`.

  CloudNativePG can publish the database's secret before its primary accepts connections, so the
  migrations first wait until the database answers, as `Ehos.Release.migrate/0` does: attempts
  bounded as a whole to three seconds, two seconds apart, for up to three minutes, then fail with
  the last error.
  """

  # At most 36 attempts of 3 s, 2 s apart: about three minutes when the database does not answer,
  # less when it refuses at once, as with Ehos.Release.
  @attempts 36
  @interval 2_000
  @attempt_timeout 3_000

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

  # Bounded as a whole: a query's own timeout does not cover the wait for a connection.
  defp answers?(repo) do
    task = Task.async(fn -> select_one(repo) end)

    case Task.yield(task, @attempt_timeout) || Task.shutdown(task, :brutal_kill) do
      {:ok, answer} -> answer
      nil -> {:error, "no answer within #{@attempt_timeout} ms"}
    end
  end

  defp select_one(repo) do
    repo.query!("SELECT 1", [], timeout: @attempt_timeout)
    :ok
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] -> {:error, Exception.message(error)}
  end
end
