defmodule Ehos.Alerts.Refusals do
  @moduledoc """
  Counts the connections and requests this node refused, by minute and by the caller's address
  (D-263), and says when refusals are so many that a person must know.

  The counts are in a table of this process, which any process adds to, so a flood never fills a
  mailbox. They are the node's own, for a little over an hour, and lost when it stops. The table takes
  no new address past about 10,000 rows, so a caller with many addresses does not fill the memory;
  past that, only the minute counts.
  """

  use GenServer

  @threshold 1_000
  @within 5
  @kept 70
  # About 1.3 MB. Processes that count at the same moment can each add one row more.
  @most_rows 10_000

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
    minute = this_minute()
    add(table, {minute, :all})
    key = {minute, address}

    if full?(table) and not :ets.member(table, key),
      do: add(table, {minute, :uncounted}),
      else: add(table, key)
  rescue
    # The count is starting again after a crash: a refusal is answered whether it is counted or not.
    ArgumentError -> :ok
  end

  defp full?(table), do: :ets.info(table, :size) >= @most_rows

  defp add(table, key) do
    _count = :ets.update_counter(table, key, 1, {key, 0})
    :ok
  end

  @doc "How many this node refused in each minute from `from` to before `to`, a minute without one left out."
  @spec by_minute(minute(), minute(), atom()) :: %{minute() => pos_integer()}
  def by_minute(from, to, table \\ __MODULE__) do
    for minute <- from..(to - 1)//1,
        [{_key, count}] <- [:ets.lookup(table, {minute, :all})],
        into: %{},
        do: {minute, count}
  end

  @doc """
  The address this node refused most often from the minute `from` to before `to`, and how many
  times; an IPv6 one, which stands for its /64, with its prefix. `nil` when it refused
  none, and `:uncounted` when it did not count each address in one of these minutes.
  """
  @spec most(minute(), minute(), atom()) :: {String.t(), pos_integer()} | :uncounted | nil
  def most(from, to, table \\ __MODULE__) do
    if Enum.any?(from..(to - 1)//1, &:ets.member(table, {&1, :uncounted})),
      do: :uncounted,
      else: counted_most(from, to, table)
  end

  defp counted_most(from, to, table) do
    table
    |> :ets.select([
      {{{:"$1", :"$2"}, :"$3"}, [{:>=, :"$1", from}, {:<, :"$1", to}, {:is_binary, :"$2"}],
       [{{:"$2", :"$3"}}]}
    ])
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {address, counts} -> {address, Enum.sum(counts)} end)
    |> Enum.max_by(&elem(&1, 1), fn -> nil end)
    |> with_prefix()
  end

  defp with_prefix({address, count}),
    do: {if(address =~ ":", do: address <> "/64", else: address), count}

  defp with_prefix(nil), do: nil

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
