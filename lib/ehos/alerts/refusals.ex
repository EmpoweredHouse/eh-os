defmodule Ehos.Alerts.Refusals do
  @moduledoc """
  Counts the connections and requests this node refused, by minute and by the caller's address
  (D-263), and says when refusals are so many that a person must know.

  The counts are in a table of this process, which any process adds to, so a flood never fills a
  mailbox. They are the node's own, for an hour, and lost when it stops. An address is refused only
  past its limits, so the table holds few of them.
  """

  use GenServer

  @threshold 1_000
  @within 5
  @kept 60

  @typedoc "A minute, in whole minutes since the Unix epoch."
  @type minute :: integer()

  @doc "Starts the count. `opts` may give another `name`, which is its table's too."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, name, name: name)
  end

  @doc "How many refusals within 5 minutes are told."
  @spec threshold() :: pos_integer()
  def threshold, do: @threshold

  @doc "The minute of `time`."
  @spec minute(DateTime.t()) :: minute()
  def minute(time), do: time |> DateTime.to_unix() |> Integer.floor_div(60)

  @doc "Counts one refusal to the caller at `address`, as `Ehos.Alerts.refused/1` says."
  @spec count(String.t(), atom()) :: :ok
  def count(address, table \\ __MODULE__) do
    key = {this_minute(), address}
    _count = :ets.update_counter(table, key, 1, {key, 0})
    :ok
  rescue
    # The count is starting again after a crash: a refusal is answered whether it is counted or not.
    ArgumentError -> :ok
  end

  @doc "What this node refused from the minute `from` to before `to`, by minute and address."
  @spec counts(minute(), minute(), atom()) :: [{{minute(), String.t()}, pos_integer()}]
  def counts(from, to, table \\ __MODULE__) do
    :ets.select(table, [
      {{{:"$1", :_}, :_}, [{:>=, :"$1", from}, {:<, :"$1", to}], [:"$_"]}
    ])
  end

  @doc """
  Whether some 5 minutes from the minute `from` on hold as many refusals as are told, by the counts
  of each minute.

      iex> Ehos.Alerts.Refusals.many?(%{10 => 600, 14 => 400}, 10)
      true
      iex> Ehos.Alerts.Refusals.many?(%{10 => 600, 15 => 400}, 10)
      false
      iex> Ehos.Alerts.Refusals.many?(%{10 => 600, 14 => 400}, 11)
      false
  """
  @spec many?(%{minute() => non_neg_integer()}, minute()) :: boolean()
  def many?(by_minute, from) do
    Enum.any?(by_minute, fn {first, _count} ->
      first >= from and
        Enum.sum_by(first..(first + @within - 1), &Map.get(by_minute, &1, 0)) >= @threshold
    end)
  end

  @impl true
  def init(table) do
    _table = :ets.new(table, [:named_table, :public, write_concurrency: true])
    _timer = :timer.send_interval(:timer.minutes(1), :forget)
    {:ok, table}
  end

  @impl true
  def handle_info(:forget, table) do
    oldest = this_minute() - @kept - 1
    _deleted = :ets.select_delete(table, [{{{:"$1", :_}, :_}, [{:<, :"$1", oldest}], [true]}])
    {:noreply, table}
  end

  # The system's clock and not `Ehos.Clock`: any process counts, a listener's among them, and what
  # is counted when decides nothing here.
  defp this_minute, do: minute(DateTime.utc_now())
end
