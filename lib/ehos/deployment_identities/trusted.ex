defmodule Ehos.DeploymentIdentities.Trusted do
  @moduledoc """
  The ids of the GitHub repositories some trust in force names, kept in memory on each node, so an
  exchange whose repository nobody trusts is refused before it reaches the database (D-110,
  "The exchange", step 2).

  The set is read again whenever a trust is set or removed on any node, told over
  `Ehos.PubSub`, and every minute in case a message was lost. Until it has been read once, every
  repository is asked of the database. In the tests, where each test owns its rows, it is not
  started and `trusted?/1` asks the database each time.
  """

  use GenServer

  import Ecto.Query, only: [from: 2]

  alias Ehos.DeploymentIdentities.DeploymentIdentity
  alias Ehos.Repo

  @table __MODULE__
  @topic "deployment_identities"
  @refresh_ms :timer.minutes(1)

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Whether a trust in force names the repository `repository_id`."
  @spec trusted?(pos_integer()) :: boolean()
  def trusted?(repository_id) when is_integer(repository_id) do
    case read() do
      {:ok, ids} -> MapSet.member?(ids, repository_id)
      :unread -> in_database?(repository_id)
    end
  end

  @doc "Tells every node that the trusts changed, after the change has committed."
  @spec changed() :: :ok
  def changed do
    # A message lost is made up for by the minute's refresh.
    _ = Phoenix.PubSub.broadcast(Ehos.PubSub, @topic, :changed)
    :ok
  end

  @impl true
  def init(_opts) do
    _table = :ets.new(@table, [:named_table, :protected, read_concurrency: true])
    :ok = Phoenix.PubSub.subscribe(Ehos.PubSub, @topic)
    {:ok, nil, {:continue, :refresh}}
  end

  @impl true
  def handle_continue(:refresh, state), do: {:noreply, refreshed(state)}

  @impl true
  def handle_info(:changed, state), do: {:noreply, refreshed(state)}
  def handle_info(:refresh, state), do: {:noreply, refreshed(state)}

  defp refreshed(timer) do
    _ = if timer, do: Process.cancel_timer(timer)

    ids =
      Repo.all(
        from d in DeploymentIdentity,
          where: is_nil(d.removed_at),
          distinct: true,
          select: d.repository_id
      )

    :ets.insert(@table, {:ids, MapSet.new(ids)})
    Process.send_after(self(), :refresh, @refresh_ms)
  end

  defp read do
    case :ets.whereis(@table) do
      :undefined ->
        :unread

      _table ->
        case :ets.lookup(@table, :ids) do
          [{:ids, ids}] -> {:ok, ids}
          [] -> :unread
        end
    end
  end

  defp in_database?(repository_id) do
    Repo.exists?(
      from d in DeploymentIdentity,
        where: d.repository_id == ^repository_id and is_nil(d.removed_at)
    )
  end
end
