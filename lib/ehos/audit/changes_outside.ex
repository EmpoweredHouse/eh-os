defmodule Ehos.Audit.ChangesOutside do
  @moduledoc """
  Says in EHOS's own logs that someone changed who may do what past EHOS, straight in the
  database (D-262).

  The database finds such a change itself: as a transaction that changed a right commits with no
  allowed decision beside it, a trigger adds a `rights.change_outside` row, the report, to the audit
  record. This process reads the reports every `interval` milliseconds and logs one warning for
  each change: at most 100 at a time, the first made first, and the rest counted in one more line.

  The runtime role may add rows to the audit record, so a report can be forged. What a line says is
  therefore read from the trace, `state_changes`, which that role cannot write, and a report of no
  change there is only counted, in a line of its own.

  One runs on each governance node, and each logs what it finds, so two nodes log a change twice.
  One that starts logs those of the last `look_back` milliseconds, so a restart can log a change
  again. A report stays in the audit record whether or not it was logged.

  It takes its `interval` (one minute), `look_back` (one day) and `name` as start options.
  """

  use GenServer

  alias Ehos.Audit
  alias Ehos.Repo

  require Logger

  @logged 100
  @defaults [interval: :timer.minutes(1), look_back: :timer.hours(24)]

  @typedoc """
  What a pass leaves to the next: what it saw as committed, as PostgreSQL writes a snapshot, and
  the first transaction number not yet given then.
  """
  @type mark :: {String.t(), non_neg_integer()}

  # Of the reports a pass reads, the change each is about. The number is read only if it is one.
  @change """
  state_changes AS change
  ON change.transaction = report.transaction
    AND change.id = CASE WHEN report.details ->> 'change' ~ '^[0-9]{1,18}$'
      THEN (report.details ->> 'change')::bigint END
  """

  @doc "Starts it. `opts` may give another `interval`, `look_back` and `name`."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc """
  One pass, as the process makes it every interval: logs each change reported by a transaction that
  committed since `mark`, what the pass before returned, or, without one, in the last `look_back`
  milliseconds.

  It reads by what had committed and not by time: a transaction can write its report, stay open,
  and commit long after. A mark later than the database's own transactions is of another
  database, such as one since restored, and the pass starts over.
  """
  @spec pass(mark() | nil, pos_integer()) :: mark()
  def pass(mark, look_back) do
    {snapshot, next} = seen = seen()
    {since, value} = since(mark, next, look_back)

    log_changes(changes(since, [snapshot, value]))
    log_forged(forged(since, [snapshot, value]))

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

  defp since({snapshot, next_then}, next, _look_back) when next_then <= next do
    {"""
     report.transaction >= pg_snapshot_xmin($2::text::pg_snapshot)
     AND NOT pg_visible_in_snapshot(report.transaction, $2::text::pg_snapshot)
     """, snapshot}
  end

  defp since(_none, _next, look_back) do
    from = DateTime.add(Ehos.Clock.current().utc_now(), -look_back, :millisecond)
    {"report.occurred_at >= $2::timestamp", DateTime.to_naive(from)}
  end

  # Both read what `seen/0` saw, so what commits meanwhile is the next pass's, and only the next's.
  defp reported(since) do
    """
    report.action = 'rights.change_outside'
    AND pg_visible_in_snapshot(report.transaction, $1::text::pg_snapshot)
    AND #{since}
    """
  end

  # Grouped, since a report can be forged of a change that has one. The SQL is this module's own
  # constants, here and in forged/2: each value is a parameter.
  # sobelow_skip ["SQL.Query"]
  defp changes(since, params) do
    Repo.query!(
      """
      SELECT change.id, change.operation, change.table_name, change.row_id, change.database_role,
        host(change.address), count(*) OVER ()
      FROM audit_events AS report JOIN #{@change}
      WHERE #{reported(since)}
      GROUP BY change.id
      ORDER BY change.id
      LIMIT #{@logged}
      """,
      params
    ).rows
  end

  # sobelow_skip ["SQL.Query"]
  defp forged(since, params) do
    %{rows: [[count]]} =
      Repo.query!(
        """
        SELECT count(*) FROM audit_events AS report LEFT JOIN #{@change}
        WHERE change.id IS NULL AND #{reported(since)}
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
      "The audit record has #{count} new rows under rights.change_outside that EHOS's database " <>
        "did not write: someone added them by hand"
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
