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
    Memory saying off has the caller that asks for that read wait for it, so the question that
    makes it sees a license installed through another node, and the others in those 5 seconds
    answer from memory. Memory saying on answers at once and has the read made after it, so no
    caller waits on the database while memory says on, and a license revoked or dropped through
    another node is gone for the questions after that read.
  - At each load it records a key or a license that the release revokes and that covers a stored
    license, so the features that license turned on read as lapsed from then (D-247).
  - Every hour it reads and checks everything again, so that a node nobody asks holds no license
    revoked since.
  - It also keeps when each feature, and Enterprise itself, last stopped
    (`t:Ehos.Licensing.Queue.ends/0`), for the state of a feature that is off (D-247) and the end
    of Enterprise that Home shows; while that end is near or past, Home's question waits for the
    read of the version, as memory saying off does.
  - `feature/2` asks for the state of a feature, as `Ehos.Licensing.require/1` does. Memory
    saying on counts for at most an hour after the last read of the version: past that, the
    caller waits for a read, and raises when it fails or when a read in the last 5 seconds
    failed, so a node whose reads keep failing never
    stretches the hour (D-247).

  A read of the version that fails, the database away or the query past 2 seconds, keeps what
  memory holds, and the first question 5 seconds after it ended tries again. A reload that fails
  is tried again in 5 seconds.
  In the tests the application does not start it (`Ehos.Application`'s `starts`); a test starts
  its own, with a name, keys and features of its own.
  """

  use GenServer

  require Logger

  alias Ehos.Accounts
  alias Ehos.Clock
  alias Ehos.Licensing.{Feature, Keys, License, Queue, Release, Store}

  @read_ms :timer.seconds(5)
  @check_ms :timer.hours(1)
  # Refusals no later release or clock changes: the stored license can go.
  @for_good [:kid_revoked, :jti_revoked, :expired]
  # How long a caller waits for a read or a reload before it goes on from memory.
  @call_ms :timer.seconds(2)
  # How long the read of the version may take: as long as a caller waits for it.
  @version_ms @call_ms
  # How long each query of a reload may take, which no caller waits for: a revocation is still
  # read while the database is slow.
  @load_ms :timer.seconds(15)
  # The slots of the time mark: one for the reads asked for after an answer, one for those a
  # caller waits for.
  @after_slot 1
  @wait_slot 2
  # How long memory saying on counts after the last read of the version, for feature/2.
  @fresh_ms :timer.hours(1)
  @margin_ms :timer.minutes(1)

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
  The licenses the process `name` holds, checked, and the ends the installation knows
  (`t:Ehos.Licensing.Queue.ends/0`). Memory answers; when `read?` says the held ones need a fresh look, as
  while the end of Enterprise is near or past, it waits for a read of the version, at most once
  every 5 seconds, so a renewal installed through any node shows within 5 seconds. `nil` with no such process, or
  before its first read.
  """
  @spec held_licenses(atom(), ({[License.t()], Queue.ends()} -> boolean())) ::
          {[License.t()], Queue.ends()} | nil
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
    if held && read?.(held) && read_due?(table), do: read_held(name, table), else: held
  end

  # As memory saying off does: the caller that claims the read waits for it.
  defp read_held(name, table) do
    _held? = read_then?(name, table, &(held_pair(&1) != nil))
    held_pair(table)
  end

  defp held_pair(table) do
    with [{:licenses, licenses}] <- :ets.lookup(table, :licenses),
         [{:ends, ends}] <- :ets.lookup(table, :ends) do
      {licenses, ends}
    else
      _none -> nil
    end
  end

  @doc """
  Whether the feature named `feature` is on, or why it is off, with its date
  (`t:Ehos.Licensing.Queue.feature_state/0`), as the process `name` holds the licenses and their
  ends. Read as `enabled?/2` reads, with one more rule: memory saying on that is more than an
  hour past the last read of the version waits for a read, and raises when the read fails, or
  when a read in the last 5 seconds failed. A
  feature this release does not know, and a node with no such process, answer `not_licensed`.
  """
  @spec feature(String.t(), atom()) :: Queue.feature_state()
  def feature(feature, name \\ __MODULE__) when is_binary(feature),
    do: read_feature(name, feature, &state/3)

  @doc """
  Whether the feature named `feature` is on, or why it is off, as `feature/2` reads it, without its
  rule for memory saying on past its hour: for a page that only shows the state, which neither
  waits for that read nor fails with it. The action the page offers asks `feature/2`, through
  `Ehos.Licensing.require/2`, before it adds anything.
  """
  @spec shown(String.t(), atom()) :: Queue.feature_state()
  def shown(feature, name \\ __MODULE__) when is_binary(feature),
    do: read_feature(name, feature, &shown_state/3)

  # A feature this release does not know, and a node with no such process, are `not_licensed`.
  defp read_feature(name, feature, state) do
    case :ets.whereis(name) do
      :undefined ->
        {:not_licensed, nil}

      table ->
        if known?(table, feature), do: state.(name, table, feature), else: {:not_licensed, nil}
    end
  rescue
    # The table went with its process between the lookups: nothing is on.
    ArgumentError -> {:not_licensed, nil}
  end

  # Read as enabled?/2 reads, which waits at most 2 seconds and never fails, then the state.
  defp shown_state(name, table, feature) do
    _on? = answered(name, table, &held_on?(&1, feature))
    current_state(table, feature)
  end

  defp state(name, table, feature) do
    on? = answered(name, table, &held_on?(&1, feature))

    if on? and stale?(table),
      do: read_now!(name, table, feature),
      else: current_state(table, feature)
  end

  defp current_state(table, feature) do
    case held_pair(table) do
      {licenses, ends} -> Queue.feature(licenses, feature, Clock.unix_now(), ends)
      nil -> {:not_licensed, nil}
    end
  end

  defp stale?(table) do
    case :ets.lookup(table, :read_at) do
      [{:read_at, at}] -> Clock.current().monotonic_ms() - at > @fresh_ms
      [] -> true
    end
  end

  # As an action that writes to the same database would fail when it cannot reach it.
  defp read_now!(name, table, feature) do
    case GenServer.call(name, :read_now, @call_ms) do
      :ok -> current_state(table, feature)
      :error -> raise "The licenses' version could not be read, so the license is not confirmed"
    end
  catch
    :exit, _reason ->
      reraise RuntimeError,
              "The licenses' version was not read in time, so the license is not confirmed",
              __STACKTRACE__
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

  # A read is asked for after the answer only of a process with nothing waiting: a process slow
  # to take it, as behind a slow database, holds one such message. A message waiting reads by
  # itself, so the caller that finds one asks for nothing; a system message, which reads nothing,
  # delays the read by 5 seconds at most. The mark comes first, so one caller in 5 seconds looks
  # at the mailbox.
  defp read_after(name, table) do
    _ = if claim_read?(table, @after_slot) and idle?(name), do: GenServer.cast(name, :read)
    true
  end

  # Claims the read of the next 5 seconds in `slot`: of the callers that find a read due, the one
  # that marks the slot with the time asks for it, and the others answer from memory. Each way of
  # asking has its slot, so a read asked for after an answer and still waiting keeps no caller
  # with memory saying off from waiting for one. A read already under way is not due: that caller
  # answers from memory. A caller stopped before its message went costs 5 seconds,
  # not the hour.
  defp claim_read?(table, slot) do
    [{:read_asked_at, asked}] = :ets.lookup(table, :read_asked_at)
    last = :atomics.get(asked, slot)
    now = Clock.current().monotonic_ms()
    now - last >= @read_ms and :atomics.compare_exchange(asked, slot, last, now) == :ok
  end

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

  # The caller that claims the read waits for it; a read that does not answer in time, as from a
  # slow database, leaves what memory holds: the caller is answered, never stopped. A call that
  # timed out stays in the mailbox, so a busy process holds one such message for each 5 seconds,
  # beside the one read asked for after an answer, not one for each question.
  defp read_then?(name, table, held?) do
    _ = if claim_read?(table, @wait_slot), do: GenServer.call(name, :read, @call_ms)
    held?.(table)
  catch
    :exit, _reason -> held?.(table)
  end

  @doc """
  Tells the process `name` that licenses or revocations were written: it reads and checks
  everything again before it answers. Called by the writer once its transaction commits, so that
  a license the write dropped is gone from this node's memory before the writer goes on. With no
  such process, as in a node that has not started it, it does nothing. If the reload takes longer
  than 2 seconds or fails, the writer goes on, and the reload or the next read of the version
  finds the write.

  It also mails, from the writer's process, the people whom a renewal of `required_second_factor`
  in the write covers again (D-257); a renewal that no writer mailed, as after a crash, goes with
  the next write or the next load.
  """
  @spec changed(atom()) :: :ok
  def changed(name \\ __MODULE__) do
    :ok = renewals_mailed()
    reload(name)
  end

  # After the write committed: a mail that cannot start leaves the writer to go on.
  defp renewals_mailed do
    Accounts.mail_second_factor_renewals()
  rescue
    exception ->
      Logger.warning(
        "The renewal of the required second factor could not be mailed: #{inspect(exception.__struct__)}"
      )

      :ok
  catch
    # As when the process that sends the mail is not running; its reason can carry arguments.
    :exit, _reason ->
      Logger.warning("The renewal of the required second factor could not be mailed: exit")
      :ok
  end

  defp reload(name) do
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
    # When a caller last asked for a read, after its answer or waiting for it, on the monotonic
    # clock: the table is the process's alone to write, so the marks are atomics that every caller
    # can set. It starts 5 seconds back, so the first read due can be asked for.
    asked = :atomics.new(2, signed: true)
    :ok = :atomics.put(asked, @after_slot, due - @read_ms)
    :ok = :atomics.put(asked, @wait_slot, due - @read_ms)

    true =
      :ets.insert(table, [{:features, known}, {:next_read_at, due}, {:read_asked_at, asked}])

    {:ok, %{table: table, keys: keys, version: nil, timer: nil}, {:continue, :load}}
  end

  @impl true
  def handle_continue(:load, state), do: {:noreply, loaded(state, @check_ms)}

  @impl true
  def handle_call(:load, _from, state), do: {:reply, :ok, loaded(state, @check_ms)}

  def handle_call(:read, _from, state), do: {:reply, :ok, read(state)}

  # Memory saying on is past its hour. The callers that ask together, or behind a slow read, wait
  # for one read: a read in the last hour answers them, and a read in the last 5 seconds that left
  # memory past its hour, a read that failed, fails them, so a slow database gets at most one
  # query every 5 seconds from here.
  def handle_call(:read_now, _from, state) do
    now = Clock.current().monotonic_ms()

    cond do
      read_within?(state.table, now, @fresh_ms) -> {:reply, :ok, state}
      not read_due?(state.table) -> {:reply, :error, state}
      true -> read_now(state, now)
    end
  end

  @impl true
  def handle_cast(:read, state), do: {:noreply, read(state)}

  @impl true
  def handle_info(:check, state), do: {:noreply, loaded(state, @check_ms)}

  # A message nobody asked for, as a reply that came after its caller gave up, changes nothing.
  def handle_info(_message, state), do: {:noreply, state}

  # Many callers can ask for one read; the first one due makes it.
  defp read(state) do
    now = Clock.current().monotonic_ms()
    [{:next_read_at, next}] = :ets.lookup(state.table, :next_read_at)
    read(state, now >= next, now)
  end

  defp read(state, false = _due, _now), do: state

  # The next read is due 5 seconds after this one ends, not after it starts: the reads asked for
  # behind a slow one then read nothing more.
  defp read(state, true = _due, now) do
    true = :ets.insert(state.table, {:next_read_at, now + @read_ms})

    state =
      case version() do
        {:ok, version} when version == state.version -> marked_read(state, now)
        {:ok, _changed} -> loaded(state, @check_ms)
        :error -> state
      end

    true = :ets.insert(state.table, {:next_read_at, Clock.current().monotonic_ms() + @read_ms})
    state
  end

  defp version do
    {:ok, Store.version(timeout: @version_ms)}
  rescue
    exception ->
      Logger.warning("The licenses' version could not be read: #{inspect(exception.__struct__)}")
      :error
  end

  # When the version was last read, on the monotonic clock: memory saying on counts for an hour
  # after it.
  defp marked_read(state, at) do
    true = :ets.insert(state.table, {:read_at, at})
    state
  end

  defp read_now(state, now) do
    state = read(state, true, now)

    {:reply, if(read_since?(state.table, now), do: :ok, else: :error), state}
  end

  defp read_within?(table, now, ms) do
    case :ets.lookup(table, :read_at) do
      [{:read_at, read_at}] -> now - read_at <= ms
      [] -> false
    end
  end

  defp read_since?(table, at) do
    case :ets.lookup(table, :read_at) do
      [{:read_at, read_at}] -> read_at >= at
      [] -> false
    end
  end

  # The next load is due `next_ms` after this one started, less a margin: memory saying on, which
  # counts for an hour after the read it marks, is then read again before its hour ends, and a
  # quiet node does not make a caller wait for a read every hour.
  defp from_start(next_ms, started),
    do: max(next_ms - (Clock.current().monotonic_ms() - started) - @margin_ms, 0)

  # Reads the version first: a write between the two reads raises it again, and the next read of
  # the version reads everything once more.
  defp loaded(state, next_ms) do
    _ = if state.timer, do: Process.cancel_timer(state.timer)

    {state, next} =
      try do
        started = Clock.current().monotonic_ms()
        :ok = release_revocations(state.keys)
        :ok = second_factor_cover()
        version = Store.version(timeout: @load_ms)
        kid = Store.identity(timeout: @load_ms).kid
        now = Clock.unix_now()

        context = context(state.keys, kid, Store.revocations(timeout: @load_ms), now)
        licenses = held(context, timeout: @load_ms)
        ends = Store.ends(now, timeout: @load_ms)

        true = :ets.insert(state.table, [{:licenses, licenses}, {:ends, ends}])
        {marked_read(%{state | version: version}, started), from_start(next_ms, started)}
      rescue
        exception ->
          Logger.warning("The licenses could not be read: #{inspect(exception.__struct__)}")
          {state, @read_ms}
      end

    %{state | timer: Process.send_after(self(), :check, next)}
  end

  # D-247: a key or a license that this release revokes ends the stored licenses it covers when a
  # node first loads them, as a revocation in an answer does. A write that fails leaves the load to
  # go on: the release still refuses those licenses, and the next load tries again.
  defp release_revocations(keys) do
    Store.release_revocations(keys, timeout: @load_ms)
  rescue
    exception ->
      Logger.warning(
        "The release's revocations could not be recorded: #{inspect(exception.__struct__)}"
      )

      :ok
  end

  # D-257: the end of the cover of `required_second_factor`, written where no write of licenses
  # wrote it, or wrote it out of date; then the mail of a renewal that no writer mailed. Neither
  # stops the load: the next one tries again.
  defp second_factor_cover do
    :ok = Store.sync_second_factor_cover(timeout: @load_ms)
    renewals_mailed()
  rescue
    exception ->
      Logger.warning(
        "The cover of the required second factor could not be written: #{inspect(exception.__struct__)}"
      )

      :ok
  end

  @doc """
  The stored licenses that hold against `context` (`context/4`), each checked again, as the queue
  keeps them at its time. A license that does not hold is left out, and stays stored. `opts` go
  to the query of the stored licenses, as `timeout:`.
  """
  @spec held(License.context(), keyword()) :: [License.t()]
  def held(context, opts \\ []) do
    {licenses, _refused} = checked(context, opts)
    licenses
  end

  @doc """
  `held/2`, and the `jti`s of the stored licenses refused for good: revoked, or an EE license a
  day past its `exp`. One refused for any other reason, as one signed with a key only a newer
  release knows, is neither.
  """
  @spec checked(License.context(), keyword()) :: {[License.t()], [String.t()]}
  def checked(context, opts \\ []) do
    {licenses, refused} =
      Enum.reduce(Store.licenses(opts), {[], []}, fn stored, {licenses, refused} ->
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
  the release's `keys`, the installation's identifier `sub`, the `revocations` the installation
  recorded beside the release's, the time `now`, and a day's margin past an EE license's `exp`; as
  from no report's answer, which `checked/1` sets for each stored license from its row.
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
