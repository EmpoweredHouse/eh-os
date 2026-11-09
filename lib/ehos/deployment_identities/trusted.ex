defmodule Ehos.DeploymentIdentities.Trusted do
  @moduledoc """
  The ids of the GitHub repositories some trust in force names, kept in memory on each node, so an
  exchange whose repository nobody trusts is refused before it reaches the database (D-110,
  "The exchange", step 2).

  The set is read again whenever a trust is set or removed on any node, told over
  `Ehos.PubSub`, and every minute in case a message was lost. A read that fails, the database
  away, keeps the last set and is tried again in five seconds. Until the set has been read once,
  `trusted?/1` answers no, so an exchange is refused rather than asked of the database.

  In the tests, where each test owns its rows, the application does not start it
  (`Ehos.Application`'s `starts`), so the node never marks its set as kept in memory and
  `trusted?/1` asks the database each time.
  """

  use GenServer

  import Ecto.Query, only: [from: 2]

  require Logger

  alias Ehos.DeploymentIdentities.DeploymentIdentity
  alias Ehos.Repo

  @table __MODULE__
  @topic "deployment_identities"
  @refresh_ms :timer.minutes(1)
  @retry_ms :timer.seconds(5)

  @doc false
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @doc "Whether a trust in force names the repository `repository_id`."
  @spec trusted?(pos_integer(), atom()) :: boolean()
  def trusted?(repository_id, table \\ @table) when is_integer(repository_id) do
    # In memory where this node keeps the set, which its process said as it first started, so a
    # restart in between still refuses (D-110); the database otherwise, as in the tests, whose rows
    # are each test's own.
    if table != @table or :persistent_term.get({__MODULE__, :kept}, false),
      do: in_memory?(table, repository_id),
      else: in_database?(repository_id)
  end

  @doc "Tells every node that the trusts changed, after the change has committed."
  @spec changed() :: :ok
  def changed do
    # A message lost is made up for by the minute's refresh.
    _ = Phoenix.PubSub.broadcast(Ehos.PubSub, @topic, :changed)
    :ok
  end

  @doc """
  The ids of the repositories some trust in force names, which the set is read from; a test gives
  another function as `:read`.
  """
  @spec trusted_ids() :: [pos_integer()]
  def trusted_ids do
    Repo.all(
      from d in DeploymentIdentity,
        where: is_nil(d.removed_at),
        distinct: true,
        select: d.repository_id
    )
  end

  @impl true
  def init(opts) do
    table = Keyword.get(opts, :table, @table)
    _table = :ets.new(table, [:named_table, :protected, read_concurrency: true])
    # Once per node: from now on its set is in memory, whether or not this process runs.
    _ = if table == @table, do: :persistent_term.put({__MODULE__, :kept}, true)
    :ok = Phoenix.PubSub.subscribe(Ehos.PubSub, @topic)

    {:ok, %{table: table, read: Keyword.get(opts, :read, &trusted_ids/0), timer: nil},
     {:continue, :refresh}}
  end

  @impl true
  def handle_continue(:refresh, state), do: {:noreply, refreshed(state)}

  @impl true
  def handle_info(:changed, state), do: {:noreply, refreshed(state)}
  def handle_info(:refresh, state), do: {:noreply, refreshed(state)}

  defp refreshed(state) do
    _ = if state.timer, do: Process.cancel_timer(state.timer)

    next =
      try do
        :ets.insert(state.table, {:ids, MapSet.new(state.read.())})
        @refresh_ms
      rescue
        exception ->
          Logger.warning(
            "The trusted repositories could not be read: #{inspect(exception.__struct__)}"
          )

          @retry_ms
      catch
        kind, _reason ->
          Logger.warning("The trusted repositories could not be read: #{kind}")
          @retry_ms
      end

    %{state | timer: Process.send_after(self(), :refresh, next)}
  end

  defp in_memory?(table, repository_id) do
    case :ets.whereis(table) != :undefined and :ets.lookup(table, :ids) do
      [{:ids, ids}] -> MapSet.member?(ids, repository_id)
      _unread -> false
    end
  end

  defp in_database?(repository_id) do
    Repo.exists?(
      from d in DeploymentIdentity,
        where: d.repository_id == ^repository_id and is_nil(d.removed_at)
    )
  end
end
