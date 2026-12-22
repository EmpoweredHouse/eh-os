defmodule Ehos.Licensing.Node do
  @moduledoc """
  The licenses this governance node holds in memory, checked, so that whether a feature is on is a
  lookup and a comparison with the clock (D-212, "Where the code is"). Nodes are not clustered, so
  none tells the others: each learns of a change from the database.

  - At start it makes the installation's key pair if there is none, then reads and checks every
    license, and keeps those held.
  - When a feature is asked and memory says off, it reads the version every write raises, at most
    once every 5 seconds, and reads and checks everything again when the version changed: a
    license installed through another node turns the feature on at the first check refused here.
  - Every hour it reads and checks everything again, for a key or a license revoked since.
  - It also keeps the latest `exp` of an EE license ever held, for the end of Enterprise that
    Home shows; while that end is near or past, Home's ask reads the version as a refused check
    does.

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
  # How long a refused check waits for a read before it answers from memory.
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
  Whether `feature` is on, as the process `name` holds the licenses: with memory saying on, no
  database is read and no signature checked. With no such process, as in a node that has not
  started it, nothing is on.
  """
  @spec enabled?(String.t(), atom()) :: boolean()
  def enabled?(feature, name \\ __MODULE__) when is_binary(feature) do
    case :ets.whereis(name) do
      :undefined -> false
      table -> known?(table, feature) and on?(name, table, feature)
    end
  rescue
    # The table went with its process between the lookups: nothing is on.
    ArgumentError -> false
  end

  @doc """
  Whether a license is in force, as the process `name` holds the licenses: with memory saying
  yes, no database is read. Memory saying no reads the version, as `enabled?/2` does, so a
  license that came through another node is seen within 5 seconds. With no such process, as in a
  node that has not started it, none is.
  """
  @spec in_force?(atom()) :: boolean()
  def in_force?(name \\ __MODULE__) do
    case :ets.whereis(name) do
      :undefined ->
        false

      table ->
        held_in_force?(table) or (read_due?(table) and read_then?(name, table, &held_in_force?/1))
    end
  rescue
    # The table went with its process between the lookups.
    ArgumentError -> false
  end

  @doc """
  The licenses the process `name` holds, checked, and the latest `exp` of an EE license the
  installation ever held. Memory answers; when `read?` says the held ones need a fresh look, as
  while the end of Enterprise is near or past, it reads the version first, as `in_force?/1` does,
  so a renewal installed through any node shows within 5 seconds. `nil` with no such process, or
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

  defp on?(name, table, feature),
    do:
      held_on?(table, feature) or
        (read_due?(table) and read_then?(name, table, &held_on?(&1, feature)))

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
    true = :ets.insert(table, [{:features, known}, {:next_read_at, due}])

    {:ok, %{table: table, keys: keys, version: nil, timer: nil}, {:continue, :load}}
  end

  @impl true
  def handle_continue(:load, state), do: {:noreply, loaded(state, @check_ms)}

  @impl true
  def handle_call(:read, _from, state) do
    now = Clock.current().monotonic_ms()
    [{:next_read_at, next}] = :ets.lookup(state.table, :next_read_at)
    {:reply, :ok, read(state, now >= next, now)}
  end

  @impl true
  def handle_info(:check, state), do: {:noreply, loaded(state, @check_ms)}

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

  # Reads the version first: a write between the two reads raises it again, and the next refused
  # check reads everything once more.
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
