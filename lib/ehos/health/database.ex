defmodule Ehos.Health.Database do
  @moduledoc """
  The governance plane is ready when a trivial query against its database succeeds.

  The query gives up after 800 ms, below the kubelet's default probe timeout of one second, so a
  database that hangs makes the probe fail with a reason instead of timing out without one, and a
  probe does not wait in the pool's queue for longer than the kubelet waits for it.
  """

  @behaviour Ehos.Health

  alias Ecto.Adapters.SQL

  @timeout 800

  @impl true
  def ready, do: check("SELECT 1", @timeout)

  @doc false
  # The check itself, apart so a test can make the database slower than the timeout. Its callers
  # pass literal queries: ready/0 above and that test; nothing here is reachable from a request.
  # sobelow_skip ["SQL.Query"]
  @spec check(String.t(), timeout()) :: :ok | {:error, String.t()}
  def check(query, timeout) do
    case SQL.query(Ehos.Repo, query, [], timeout: timeout) do
      {:ok, _result} -> :ok
      {:error, error} -> {:error, "database: " <> Exception.message(error)}
    end
  end
end
