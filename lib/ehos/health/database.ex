defmodule Ehos.Health.Database do
  @moduledoc """
  The governance plane is ready when a trivial query against its database succeeds.
  """

  @behaviour Ehos.Health

  alias Ecto.Adapters.SQL

  @impl true
  def ready do
    case SQL.query(Ehos.Repo, "SELECT 1", []) do
      {:ok, _result} -> :ok
      {:error, error} -> {:error, "database: " <> Exception.message(error)}
    end
  end
end
