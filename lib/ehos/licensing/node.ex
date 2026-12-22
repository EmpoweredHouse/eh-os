defmodule Ehos.Licensing.Node do
  @moduledoc """
  The licenses this governance node holds in memory, checked, so that whether a feature is on is a
  lookup and a comparison with the clock (D-212, "Where the code is"). Nodes are not clustered, so
  none tells the others: each learns of a change from the database.

  - At start it makes the installation's key pair if there is none, then reads and checks every
    license, and keeps those held.
  - A write of licenses or revocations tells its own node once it commits (`changed/1`), which
    reads and checks everything again before the writer goes on, or after it when the reload
    takes longer than 2 seconds.
  - When a feature or the license in force is asked, it reads the version every write raises, at
    most once every 5 seconds, and reads and checks everything again when the version changed.
    Memory saying off waits for that read, so the question that makes it sees a license installed
    through another node. Memory saying on answers at once and has the read made after it, so no
    caller waits on the database while memory says on, and a license revoked or dropped through
    another node is gone for the questions after that read.
  - Every hour it reads and checks everything again, so that a node nobody asks holds no license
    revoked since.
  - It also keeps the latest `exp` of an EE license ever held, for the end of Enterprise that
    Home shows; while that end is near or past, Home's question waits for the read of the
    version, as memory saying off does.

  A read that fails, the database away, keeps what memory holds and is tried again in 5 seconds.
  In the tests the application does not start it (`Ehos.Application`'s `starts`); a test starts
  its own, with a name, keys and features of its own.
  """

  use GenServer

  require Logger

  alias Ehos.Clock
  alias Ehos.Licensing.{Feature, Keys, License, Queue, Release, Store}

  @read_ms :timer.seconds(5)
  @check_ms :timer.hours(1)
  # Refusals no later release or clock changes: the stored license can go.
  @for_good [:kid_revoked, :jti_revoked, :expired]
  # How long a caller waits for a read or a reload before it goes on from memory.
  @call_ms :timer.seconds(2)

  @doc """
  Starts the node's process. Options: `name:`, which names its table too, `#{inspect(__MODULE__)}`
  by default; `keys:`, the keys the release carries (`c:Ehos.Licensing.Release.keys/0`);
  `features:`, the features the release knows (`c:Ehos.Licensing.Release.features/0`).
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    opts = Keyword.validate!(opts, [:keys, :features, name: __MODULE__])
    GenServer.start_link(__MODULE__, opts, name: opts[:name])
  end

  @doc """
  Whether `feature` is on, as the process `name` holds the licenses: the caller reads no
  database and checks no signature. With memory saying off, at most once every 5 seconds, it
  waits for the process to read the version; with memory saying on, it has the process read it
  after the answer. With no such process, as in a node that has not started it, nothing is on.
  """
  @spec enabled?(String.t(), atom()) :: boolean()
  def enabled?(feature, name \\ __MODULE__) when is_binary(feature) do
    case :ets.whereis(name) do
      :undefined -> false
      table -> known?(table, feature) and answered(name, table, &held_on?(&1, feature))
    end
  rescue
    # The table went with its process between the lookups: nothing is on.
    ArgumentError -> false
  end

  @doc """
  Whether a license is in force, as the process `name` holds the licenses, read as `enabled?/2`
  reads them: a license that came through another node is seen at the first question with a read
  due, and one that went, at the questions after the read that question has made. With no such
  process, as in a node that has not started it, none is.
  """
  @spec in_force?(atom()) :: boolean()
  def in_force?(name \\ __MODULE__) do
    case :ets.whereis(name) do
      :undefined ->
        false

      table ->
        answered(name, table, &held_in_force?/1)
    end
  rescue
    # The table went with its process between the lookups.
    ArgumentError -> false
  end

  @doc """
  The licenses the process `name` holds, checked, and the latest `exp` of an EE license the
  installation ever held. Memory answers; when `read?` says the held ones need a fresh look, as
  while the end of Enterprise is near or past, it waits for a read of the version, at most once
  every 5 seconds, so a renewal installed through any node shows within 5 seconds. `nil` with no such process, or
  before its first read.
  """
  @spec held_licenses(atom(), ({[License.t()], integer() | nil} -> boolean())) ::
          {[License.t()], integer() | nil} | nil
  def held_licenses(name \\ __MODULE__, read? \\ fn _held -> false end) do
    case :ets.whereis(name) do
      :undefined -> nil
      table -> fresh(name, table, read?)
    end
  rescue
    # The table went with its process between the lookups.
    ArgumentError -> nil
  end

  defp fresh(name, table, read?) do
    held = held_pair(table)

    if held && read?.(held) && read_due?(table),
      do: read_then(name, table, &held_pair/1),
      else: held
  end

  defp held_pair(table) do
    with [{:licenses, licenses}] <- :ets.lookup(table, :licenses),
         [{:ee_exp, ee_exp}] <- :ets.lookup(table, :ee_exp) do
      {licenses, ee_exp}
    else
      _none -> nil
    end
  end

  defp held_in_force?(table) do
    case :ets.lookup(table, :licenses) do
      [{:licenses, licenses}] -> Queue.in_force(licenses, Clock.unix_now()) != nil
      [] -> false
    end
  end

  # A feature this release does not know is off, and asks for no read.
  defp known?(table, feature) do
    case :ets.lookup(table, :features) do
      [{:features, known}] -> MapSet.member?(known, feature)
      [] -> false
    end
  end

  # Memory answers. When a read of the version is due, memory saying off waits for it, and memory
  # saying on has it made after the answer: a license gone is seen at the next question, and no
  # caller waits on a slow database while memory says on.
  defp answered(name, table, held?), do: answered(name, table, held?, read_due?(table))

  defp answered(_name, table, held?, false = _due), do: held?.(table)

  defp answered(name, table, held?, true = _due) do
    if held?.(table), do: read_after(name, table), else: read_then?(name, table, held?)
  end

  defp read_after(name, table) do
    [{:read_asked_at, asked}] = :ets.lookup(table, :read_asked_at)
    :ok = ask_once(name, asked, :atomics.get(asked, 1), Clock.current().monotonic_ms())
    true
  end

  # A read is asked for at most once every 5 seconds, by the caller that marks it with the time,
  # and only of a process with nothing waiting: a process slow to take it, as behind a slow
  # database, holds one such message, not one for each question or each 5 seconds. A message
  # waiting reads by itself, so the caller that finds one asks for nothing; a system message, which
  # reads nothing, delays the read by 5 seconds at most. A caller stopped before
  # its message went leaves the mailbox empty, so it costs 5 seconds, not the hour. The mark comes
  # first, so one caller in 5 seconds looks at the mailbox.
  defp ask_once(name, asked, last, now) when now - last >= @read_ms do
    with :ok <- :atomics.compare_exchange(asked, 1, last, now),
         true <- idle?(name) do
      GenServer.cast(name, :read)
    else
      _not_asked -> :ok
    end
  end

  defp ask_once(_name, _asked, _last, _now), do: :ok

  defp idle?(name) do
    case Process.whereis(name) do
      nil -> false
      pid -> Process.info(pid, :message_queue_len) == {:message_queue_len, 0}
    end
  end

  defp held_on?(table, feature) do
    case :ets.lookup(table, :licenses) do
      [{:licenses, licenses}] -> Queue.enabled?(licenses, feature, Clock.unix_now())
      [] -> false
    end
  end

  defp read_due?(table) do
    case :ets.lookup(table, :next_read_at) do
      [{:next_read_at, next}] -> Clock.current().monotonic_ms() >= next
      [] -> false
    end
  end

  # A read that does not answer in time, as from a slow database, leaves what memory holds: the
  # caller is answered, never stopped.
  defp read_then?(name, table, held?) do
    :ok = GenServer.call(name, :read, @call_ms)
    held?.(table)
  catch
    :exit, _reason -> held?.(table)
  end

  defp read_then(name, table, held) do
    :ok = GenServer.call(name, :read, @call_ms)
    held.(table)
  catch
    :exit, _reason -> held.(table)
  end

  @doc """
  Tells the process `name` that licenses or revocations were written: it reads and checks
  everything again before it answers. Called by the writer once its transaction commits, so that
  a license the write dropped is gone from this node's memory before the writer goes on. With no
  such process, as in a node that has not started it, it does nothing. If the reload takes longer
  than 2 seconds or fails, the writer goes on, and the reload or the next read of the version
  finds the write.
  """
  @spec changed(atom()) :: :ok
  def changed(name \\ __MODULE__) do
    GenServer.call(name, :load, @call_ms)
  catch
    :exit, _reason -> :ok
  end

  @impl true
  def init(opts) do
    name = opts[:name]
    release = Release.current()
    features = Keyword.get_lazy(opts, :features, &release.features/0)
    keys = Keyword.get_lazy(opts, :keys, &release.keys/0)

    table = :ets.new(name, [:named_table, :protected, read_concurrency: true])
    # The monotonic clock can start below zero, so the first read is due from now, not from 0.
    due = Clock.current().monotonic_ms()
    known = MapSet.new(features, &Feature.name/1)
    # When a caller last asked for a read after its answer, on the monotonic clock: the table is
    # the process's alone to write, so the mark is an atomic that every caller can set. It starts
    # 5 seconds back, so the first read due can be asked for.
    asked = :atomics.new(1, signed: true)
    :ok = :atomics.put(asked, 1, due - @read_ms)

    true =
      :ets.insert(table, [{:features, known}, {:next_read_at, due}, {:read_asked_at, asked}])

    {:ok, %{table: table, keys: keys, version: nil, timer: nil}, {:continue, :load}}
  end

  @impl true
  def handle_continue(:load, state), do: {:noreply, loaded(state, @check_ms)}

  @impl true
  def handle_call(:load, _from, state), do: {:reply, :ok, loaded(state, @check_ms)}

  def handle_call(:read, _from, state), do: {:reply, :ok, read(state)}

  @impl true
  def handle_cast(:read, state), do: {:noreply, read(state)}

  @impl true
  def handle_info(:check, state), do: {:noreply, loaded(state, @check_ms)}

  # Many callers can ask for one read; the first one due makes it.
  defp read(state) do
    now = Clock.current().monotonic_ms()
    [{:next_read_at, next}] = :ets.lookup(state.table, :next_read_at)
    read(state, now >= next, now)
  end

  defp read(state, false = _due, _now), do: state

  defp read(state, true = _due, now) do
    true = :ets.insert(state.table, {:next_read_at, now + @read_ms})
    if changed?(state), do: loaded(state, @check_ms), else: state
  end

  defp changed?(state) do
    Store.version() != state.version
  rescue
    exception ->
      Logger.warning("The licenses' version could not be read: #{inspect(exception.__struct__)}")
      false
  end

  # Reads the version first: a write between the two reads raises it again, and the next read of
  # the version reads everything once more.
  defp loaded(state, next_ms) do
    _ = if state.timer, do: Process.cancel_timer(state.timer)

    {state, next} =
      try do
        version = Store.version()
        context = context(state.keys, Store.identity().kid, Store.revocations(), Clock.unix_now())
        true = :ets.insert(state.table, [{:licenses, held(context)}, {:ee_exp, Store.ee_exp()}])
        {%{state | version: version}, next_ms}
      rescue
        exception ->
          Logger.warning("The licenses could not be read: #{inspect(exception.__struct__)}")
          {state, @read_ms}
      end

    %{state | timer: Process.send_after(self(), :check, next)}
  end

  @doc """
  The stored licenses that hold against `context` (`context/4`), each checked again, as the queue
  keeps them at its time. A license that does not hold is left out, and stays stored.
  """
  @spec held(License.context()) :: [License.t()]
  def held(context) do
    {licenses, _refused} = checked(context)
    licenses
  end

  @doc """
  `held/1`, and the `jti`s of the stored licenses refused for good: revoked, or an EE license a
  day past its `exp`. One refused for any other reason, as one signed with a key only a newer
  release knows, is neither.
  """
  @spec checked(License.context()) :: {[License.t()], [String.t()]}
  def checked(context) do
    {licenses, refused} =
      Enum.reduce(Store.licenses(), {[], []}, fn stored, {licenses, refused} ->
        # D-254: each stored license is checked as it came, from a report's answer or not.
        case License.verify(stored.token, %{context | from_report: stored.from_report}) do
          {:ok, license} -> {[license | licenses], refused}
          {:error, reason} when reason in @for_good -> {licenses, [stored.jti | refused]}
          {:error, _reason} -> {licenses, refused}
        end
      end)

    {Queue.held(licenses, context.now), refused}
  end

  @doc """
  What a license is checked against (`t:Ehos.Licensing.License.context/0`) when it is loaded again:
  the release's `keys`, the installation's identifier `sub`, the `revocations` of its answers
  beside the release's, the time `now`, and a day's margin past an EE license's `exp`; as from no
  report's answer, which `checked/1` sets for each stored license from its row.
  """
  @spec context(Keys.t(), String.t(), map(), integer()) :: License.context()
  def context(%Keys{} = keys, sub, revocations, now) do
    %{
      keys: keys.keys,
      revoked_kids: MapSet.union(keys.revoked_kids, revocations.kids),
      revoked_jtis: MapSet.union(MapSet.new(Map.keys(keys.revoked_jtis)), revocations.jtis),
      sub: sub,
      now: now,
      margin: Queue.margin(),
      from_report: false
    }
  end
end
