defmodule Ehos.Audit.ChangesOutside do
  @moduledoc """
  Says in EHOS's own logs that someone changed who may do what past EHOS, straight in the
  database (D-266).

  The database finds such a change itself: as a transaction that changed a right commits with no
  allowed decision beside it, a trigger adds a `rights.change_outside` row, the report, to the audit
  record. This process finds the same changes every `interval` milliseconds and logs one warning for
  each: at most 100 at a time, the first made first, and the rest counted in one more line.

  The runtime role may add rows to the audit record, so a report can be forged and hold anything of
  any size. So the changes are read from the trace, `state_changes`, which that role cannot write,
  and no report is read. Those of a transaction that changed no right are only counted, in a line of
  their own.

  One runs on each governance node, and each logs what it finds, so two nodes log a change twice.
  One that starts logs those of the last `look_back` milliseconds, so a restart can log a change
  again. A report stays in the audit record whether or not it was logged.

  It takes its `interval` (one minute), `look_back` (one day) and `name` as start options.
  """

  use GenServer

  alias Ehos.Audit
  alias Ehos.Repo

  require Logger

  @action "rights.change_outside"
  @logged 100
  @counted 10_000
  @defaults [interval: :timer.minutes(1), look_back: :timer.hours(24)]

  @typedoc """
  What a pass leaves to the next: what it saw as committed, as PostgreSQL writes a snapshot, and
  the first transaction number not yet given then.
  """
  @type mark :: {String.t(), non_neg_integer()}

  @doc "Starts it. `opts` may give another `interval`, `look_back` and `name`."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc """
  One pass, as the process makes it every interval: logs each change with no decision that committed
  since `mark`, what the pass before returned, or, without one, in the last `look_back`
  milliseconds.

  It reads by what had committed and not by time: a transaction can write its report, stay open,
  and commit long after. A mark later than the database's own transactions is of another
  database, such as one since restored, and the pass starts over.
  """
  @spec pass(mark() | nil, pos_integer()) :: mark()
  def pass(mark, look_back) do
    {snapshot, next} = seen = seen()
    {since, value} = since(mark, next, look_back)

    # Both read first: a pass that fails between them would log its changes again.
    {changes, forged} = {changes(since, [snapshot, value]), forged(since, [snapshot, value])}
    log_changes(changes)
    log_forged(forged)

    seen
  end

  @impl true
  def init(opts) do
    state = @defaults |> Keyword.merge(opts) |> Map.new() |> Map.put(:mark, nil)
    {:ok, scheduled(state)}
  end

  @impl true
  def handle_info(:pass, state), do: {:noreply, scheduled(%{state | mark: passed(state)})}

  # A pass that fails, as each does while the database is away, is made again an interval later from
  # the same mark. Raising would lose the mark, and use up the restarts of the application's own
  # supervisor.
  defp passed(%{mark: mark, look_back: look_back}) do
    pass(mark, look_back)
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      Logger.warning(
        "The changes made outside EHOS could not be read: #{Exception.message(error)}"
      )

      mark
  end

  defp scheduled(state) do
    _timer = Process.send_after(self(), :pass, state.interval)
    state
  end

  defp seen do
    %{rows: [[snapshot, next]]} =
      Repo.query!(
        "SELECT seen::text, pg_snapshot_xmax(seen)::text::bigint FROM pg_current_snapshot() AS seen"
      )

    {snapshot, next}
  end

  # Which rows a pass reads: those of the transactions that committed since the mark, or, without
  # one, those written since `time`, a column of each table. $1 is what `seen/0` saw: what commits
  # meanwhile is the next pass's, and only the next's.
  defp since({snapshot, next_then}, next, _look_back) when next_then <= next do
    {fn _time ->
       """
       pg_visible_in_snapshot(transaction, $1::text::pg_snapshot)
       AND transaction >= pg_snapshot_xmin($2::text::pg_snapshot)
       AND NOT pg_visible_in_snapshot(transaction, $2::text::pg_snapshot)
       """
     end, snapshot}
  end

  defp since(_none, _next, look_back) do
    from = DateTime.add(Ehos.Clock.current().utc_now(), -look_back, :millisecond)

    {fn time ->
       "pg_visible_in_snapshot(transaction, $1::text::pg_snapshot) AND #{time} >= $2::timestamp"
     end, DateTime.to_naive(from)}
  end

  # From the trace, by the same test as the trigger that reports. The SQL is this module's own
  # constants, here and in forged/2: each value is a parameter.
  # sobelow_skip ["SQL.Query"]
  defp changes(since, params) do
    Repo.query!(
      """
      SELECT id, operation, table_name, row_id, database_role, host(address), count(*) OVER ()
      FROM state_changes AS change
      WHERE #{since.("changed_at AT TIME ZONE 'UTC'")}
        AND NOT EXISTS (
          SELECT FROM audit_events AS decision
          WHERE decision.transaction = change.transaction
            AND decision.outcome = 'allowed'
            AND decision.action <> '#{@action}'
        )
      ORDER BY id
      LIMIT #{@logged}
      """,
      params
    ).rows
  end

  # Never the reports' details, which can be of any size, nor more than @counted of them.
  # sobelow_skip ["SQL.Query"]
  defp forged(since, params) do
    %{rows: [[count]]} =
      Repo.query!(
        """
        SELECT count(*) FROM (
          SELECT FROM audit_events AS report
          WHERE action = '#{@action}'
            AND #{since.("occurred_at")}
            AND NOT EXISTS (
              SELECT FROM state_changes AS change WHERE change.transaction = report.transaction
            )
          LIMIT #{@counted}
        ) AS forged
        """,
        params
      )

    count
  end

  defp log_changes([]), do: :ok

  defp log_changes([[_id, _operation, _table, _row, _role, _address, count] | _rest] = changes) do
    Enum.each(changes, &(&1 |> line() |> Logger.warning()))

    if count > @logged do
      Logger.warning(
        "#{count - @logged} more rights were changed outside EHOS: the audit record has each, " <>
          "under rights.change_outside"
      )
    end

    :ok
  end

  defp log_forged(0), do: :ok

  defp log_forged(count) do
    Logger.warning(
      "The audit record has #{if count == @counted, do: "at least "}#{count} new rows under " <>
        "rights.change_outside that EHOS's database did not write: someone added them by hand"
    )
  end

  defp line([id, operation, table, row, role, address, _count]) do
    "A right was changed outside EHOS, with no decision in the audit record: " <>
      "#{operation} in #{table} of the row #{given(row)}, by the database role #{given(role)} " <>
      "from #{given(address)}. The audit record says what changed, under rights.change_outside, " <>
      "as change #{id}"
  end

  # What a row's id holds is up to whoever wrote the row: cut, quoted, and no line of its own.
  defp given(value), do: value |> Audit.given() |> inspect()
end
