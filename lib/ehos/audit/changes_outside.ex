defmodule Ehos.Audit.ChangesOutside do
  @moduledoc """
  Says in EHOS's own logs that someone changed who may do what past EHOS, straight in the
  database (D-262).

  The database finds such a change itself: as a transaction that changed a right commits with no
  allowed decision beside it, a trigger adds a `rights.change_outside` row, the report, to the audit
  record. This process reads the reports every `interval` milliseconds and logs one warning for
  each it has not logged: at most 100 at a time, and the rest counted in one more line.

  One runs on each governance node, and each logs what it finds, so two nodes log a report twice.
  One that starts logs the reports of the last `look_back` milliseconds, so a restart can log a
  report again. A report stays in the audit record whether or not it was logged.

  It takes its `interval` (one minute), `look_back` (one day) and `name` as start options.
  """

  use GenServer

  import Ecto.Query, warn: false

  alias Ehos.Audit
  alias Ehos.Audit.Event
  alias Ehos.Repo

  require Logger

  @action "rights.change_outside"
  @logged 100
  @defaults [interval: :timer.minutes(1), look_back: :timer.hours(24)]

  @typedoc """
  What a pass leaves to the next: the oldest transaction that was still open, as PostgreSQL numbers
  them, and the reports already logged of that transaction or a later one.
  """
  @type mark :: {non_neg_integer(), MapSet.t(Ecto.UUID.t())}

  @doc "Starts it. `opts` may give another `interval`, `look_back` and `name`."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc """
  One pass, as the process makes it every interval: logs each report not logged since `mark`, what
  the pass before returned, or, without one, each of the last `look_back` milliseconds.

  It reads by transaction and not by time: a transaction can write its report, stay open, and
  commit long after. A number below the mark's is another database, such as one restored, and the
  pass starts over.
  """
  @spec pass(mark() | nil, pos_integer()) :: mark()
  def pass(mark, look_back) do
    # Read before the reports: what commits between the two is read now and again next time.
    oldest_open = oldest_open()
    {reports, logged} = unread(mark, oldest_open, look_back)

    reports |> Enum.reject(fn {event, _transaction} -> event.id in logged end) |> log()

    {oldest_open,
     for(
       {event, transaction} <- reports,
       transaction >= oldest_open,
       into: MapSet.new(),
       do: event.id
     )}
  end

  @impl true
  def init(opts) do
    state = @defaults |> Keyword.merge(opts) |> Map.new() |> Map.put(:mark, nil)
    {:ok, state, {:continue, :pass}}
  end

  @impl true
  def handle_continue(:pass, state), do: {:noreply, passed(state)}

  @impl true
  def handle_info(:pass, state), do: {:noreply, passed(state)}

  defp passed(state) do
    state = %{state | mark: pass(state.mark, state.look_back)}
    _timer = Process.send_after(self(), :pass, state.interval)
    state
  end

  defp oldest_open do
    %{rows: [[oldest]]} =
      Repo.query!("SELECT pg_snapshot_xmin(pg_current_snapshot())::text::bigint")

    oldest
  end

  defp unread({from, logged}, oldest_open, _look_back) when from <= oldest_open do
    {Repo.all(
       from e in reported(), where: fragment("transaction >= ?::bigint::text::xid8", ^from)
     ), logged}
  end

  defp unread(_none, _oldest_open, look_back) do
    since = DateTime.add(Ehos.Clock.current().utc_now(), -look_back, :millisecond)
    {Repo.all(from e in reported(), where: e.occurred_at >= ^since), MapSet.new()}
  end

  defp reported do
    from e in Event,
      where: e.action == @action,
      order_by: [e.occurred_at, e.id],
      select: {e, fragment("transaction::text::bigint")}
  end

  defp log(reports) do
    {said, rest} = Enum.split(reports, @logged)
    Enum.each(said, fn {event, _transaction} -> event |> line() |> Logger.warning() end)

    if rest != [] do
      Logger.warning(
        "#{length(rest)} more rights were changed outside EHOS: the audit record has each, " <>
          "under #{@action}"
      )
    end

    :ok
  end

  # The runtime role may add rows to the audit record, so a report can be forged and hold anything:
  # each value is cut and shown quoted, and starts no line of its own.
  defp line(%Event{id: id, details: details}) do
    "A right was changed outside EHOS, with no decision in the audit record: " <>
      "#{given(details, "operation")} in #{given(details, "table")} of the row " <>
      "#{given(details, "row")}, by the database role #{given(details, "database_role")} from " <>
      "#{given(details, "address")}. The audit record's row #{id} says what changed"
  end

  defp given(details, key), do: details |> Map.get(key) |> Audit.given() |> inspect()
end
