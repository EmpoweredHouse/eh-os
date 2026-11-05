defmodule Ehos.Health do
  @moduledoc """
  Whether this node can do its work, as the cluster's readiness probe asks it.

  Readiness is deliberately narrow: the governance plane is ready when its own database answers.
  It does not check other services, because a probe that fails whenever a dependency does takes
  every replica out of service at once.

  A behaviour, so the probe's tests need no database that fails (`Ehos.HealthMock`). The
  implementation is `Ehos.HealthImpl`, chosen at compile time with
  `config :ehos, Ehos.Health, impl: …` (D-160).
  """

  use Boundary

  @doc "Returns `:ok` when the node is ready to serve, or the reason it is not."
  @callback ready() :: :ok | {:error, String.t()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.HealthImpl do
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
