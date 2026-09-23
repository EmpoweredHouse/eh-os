defmodule Ehos.Health.Database do
  @moduledoc """
  The governance plane is ready when a trivial query against its database succeeds.

  The check gives up after 800 ms, below the probe's timeout of one second, so a database that
  hangs or cannot be reached makes the probe fail with a reason instead of timing out without one.
  The limit covers the whole call, including the wait for a free connection: neither the query's
  `:timeout` nor DBConnection's `:deadline` bounds that wait, and with no live connection a query
  waits about four seconds in the pool's queue before it fails.
  """

  @behaviour Ehos.Health

  @timeout 800

  @impl true
  def ready, do: check("SELECT 1", @timeout)

  @doc false
  # The check itself, apart so tests and Ehos.Release can choose the limit. Its callers pass literal
  # queries (ready/0, Ehos.Release and tests); nothing here is reachable from a request.
  # sobelow_skip ["SQL.Query"]
  @spec check(String.t(), timeout(), module()) :: :ok | {:error, String.t()}
  def check(query, timeout, repo \\ Ehos.Repo) do
    # The task queries the same instance of the repository as its caller, dynamic or not.
    instance = repo.get_dynamic_repo()

    task =
      Task.async(fn ->
        repo.put_dynamic_repo(instance)
        repo.query(query, [], timeout: timeout)
      end)

    case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
      {:ok, {:ok, _result}} -> :ok
      {:ok, {:error, error}} -> {:error, "database: " <> Exception.message(error)}
      nil -> {:error, "database: no answer within #{timeout} ms"}
    end
  end
end
