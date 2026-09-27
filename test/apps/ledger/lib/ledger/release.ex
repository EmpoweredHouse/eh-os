defmodule Ledger.Release do
  @moduledoc """
  Runs the migrations from the release, before the application starts:
  `bin/ledger eval "Ledger.Release.migrate()"`.
  """

  def migrate do
    Application.load(:ledger)

    for repo <- Application.fetch_env!(:ledger, :ecto_repos) do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end

    :ok
  end
end
