defmodule Ehos.DataAccess.Watch do
  @moduledoc """
  One watch of the `EhosSession`s in `ehos-system`, on each governance node, that serves every
  request waiting there for a session's role (D-171, D-177), and keeps EHOS's sessions in step
  with what the operator reports (`Ehos.DataAccess.observed/1`, `Ehos.DataAccess.reconcile/1`)
  and with who still may hold them (`Ehos.DataAccess.revoke_unheld/1`).

  A request waits with `await/2`: the watch answers it once the operator says the role is
  applied, or that it ends, or after `wait`, 45 seconds unless given: longer than CloudNativePG's
  30-second requeue and than D-177's 30 seconds for 50 sessions opened together. Besides the
  watch's events, it lists the objects every `interval`, 10 seconds unless given, and every
  second while a request waits, so a change the watch missed is seen too. A watch that ends is
  started again at the next pass.

  It also admits the decisions that open a session on its node, `decisions` at a time, 4 unless
  given (`admitted/3`): each holds a database connection while it waits for its locks, and
  openings queued behind one instance's lock would otherwise take the pool's every connection.

  It keeps of each object its name and its conditions, never its spec, so no verifier is in its
  state or its reports.

  Start options: `name`, `wait` and `interval`, in milliseconds, and `decisions`.
  """

  use GenServer

  require Logger

  alias Ehos.DataAccess
  alias Ehos.DataAccess.Cluster

  @wait 45_000
  @interval 10_000
  @waiting_interval 1_000
  @decisions 4
  # How long a decision waits for its turn, beyond which it is refused.
  @admission_wait 60_000

  @typedoc "What a waiting request is answered."
  @type outcome :: :applied | {:ended, reason :: String.t(), message :: String.t()} | :timeout

  @doc false
  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(opts),
    do: %{id: Keyword.get(opts, :name, __MODULE__), start: {__MODULE__, :start_link, [opts]}}

  @doc "Starts the watch, named `name` (`#{inspect(__MODULE__)}` unless given)."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    opts =
      Keyword.validate!(opts,
        name: __MODULE__,
        wait: @wait,
        interval: @interval,
        decisions: @decisions
      )

    GenServer.start_link(__MODULE__, opts, name: opts[:name])
  end

  @doc """
  Runs `decide`, a decision that opens a session for the person `who`, once it is one of the
  watch's `decisions` at a time on this node and the only one of that person's, and answers what
  it answers; `:unavailable` when no watch runs or the turn does not come within a minute. A
  person's decisions wait for one another under a lock of theirs, so one person never holds more
  than one turn.
  """
  @spec admitted(GenServer.server(), term(), (-> result)) :: result | :unavailable
        when result: term()
  def admitted(server, who, decide) when is_function(decide, 0) do
    turn = make_ref()

    case admit(server, turn, who) do
      :ok ->
        try do
          decide.()
        after
          GenServer.cast(server, {:release, turn})
        end

      :unavailable ->
        :unavailable
    end
  end

  # A caller that gives up withdraws its turn, so one granted after it stopped waiting, to a
  # process that lives on, as a kept-alive connection's does, is freed again.
  defp admit(server, turn, who) do
    GenServer.call(server, {:admit, turn, who}, @admission_wait)
  catch
    :exit, _reason ->
      GenServer.cast(server, {:release, turn})
      :unavailable
  end

  @doc """
  Waits for the session whose object is named `name`: `:applied` once its role is
  applied, `{:ended, reason, message}` once the operator ends it first, with the reason and the
  message of its `Ended` condition, `:timeout` past the watch's wait, and `:unavailable` when no
  watch runs.
  """
  @spec await(GenServer.server(), String.t()) :: outcome() | :unavailable
  def await(server, name) when is_binary(name) do
    GenServer.call(server, {:await, name}, :infinity)
  catch
    :exit, _reason -> :unavailable
  end

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)

    state = %{
      wait: opts[:wait],
      interval: opts[:interval],
      waiters: %{},
      seen: %{},
      decisions: opts[:decisions],
      admitted: %{},
      queue: :queue.new(),
      watcher: nil,
      worker: start_worker(),
      reconciling: false,
      timer: nil
    }

    {:ok, state, {:continue, :pass}}
  end

  @impl true
  def handle_continue(:pass, state), do: {:noreply, pass(state)}

  @impl true
  def handle_call({:await, name}, from, state) do
    case outcome(Map.get(state.seen, name)) do
      nil ->
        timer = Process.send_after(self(), {:timeout, name, from}, state.wait)
        waiters = Map.update(state.waiters, name, [{from, timer}], &[{from, timer} | &1])
        {:noreply, state |> Map.put(:waiters, waiters) |> soon()}

      outcome ->
        {:reply, outcome, state}
    end
  end

  def handle_call({:admit, turn, who}, {pid, _tag} = from, state) do
    if map_size(state.admitted) < state.decisions and not holding?(state, who) do
      {:reply, :ok, grant(state, turn, pid, who)}
    else
      {:noreply, %{state | queue: :queue.in({from, turn, who}, state.queue)}}
    end
  end

  @impl true
  def handle_cast({:release, turn}, state), do: {:noreply, released(state, turn)}

  @impl true
  def handle_info({:ehos_session, "DELETED", object}, state) do
    _gone =
      work(state, fn -> role_of(object) && DataAccess.gone(role_of(object)) end)

    {:noreply, %{state | seen: Map.delete(state.seen, name_of(object))}}
  end

  def handle_info({:ehos_session, _type, object}, state) do
    _observed = work(state, fn -> DataAccess.observed(object) end)
    {:noreply, seen(state, object)}
  end

  # A decision's caller that dies releases its turn.
  def handle_info({:DOWN, monitor, :process, _pid, _reason}, state) do
    case Enum.find(state.admitted, fn {_turn, {held, _pid, _who}} -> held == monitor end) do
      {turn, _held} -> {:noreply, released(state, turn)}
      nil -> {:noreply, state}
    end
  end

  def handle_info(:pass, state), do: {:noreply, pass(%{state | timer: nil})}

  def handle_info({:timeout, name, from}, state) do
    GenServer.reply(from, :timeout)

    waiters =
      case Enum.reject(Map.get(state.waiters, name, []), fn {waiting, _timer} ->
             waiting == from
           end) do
        [] -> Map.delete(state.waiters, name)
        left -> Map.put(state.waiters, name, left)
      end

    {:noreply, %{state | waiters: waiters}}
  end

  def handle_info({:EXIT, pid, reason}, %{watcher: pid} = state) do
    Logger.info("The sessions' watch ended (#{inspect(reason, limit: 5)}); it starts again")
    {:noreply, %{state | watcher: nil}}
  end

  # Its reason can carry a call's arguments, so it is not printed.
  def handle_info({:EXIT, pid, _reason}, %{worker: pid} = state) do
    Logger.warning("The sessions' worker stopped; it starts again")
    {:noreply, %{state | worker: start_worker(), reconciling: false}}
  end

  def handle_info(:reconciled, state), do: {:noreply, %{state | reconciling: false}}

  def handle_info({:EXIT, _pid, _reason}, state), do: {:noreply, state}

  # A crash report prints the state and the last message: neither shows an object's spec, so no
  # verifier, only names and conditions.
  @impl true
  def format_status(status) do
    status
    |> Map.update(:state, nil, &Map.delete(&1, :seen))
    |> Map.update(:message, nil, &without_spec/1)
  end

  defp without_spec({:ehos_session, type, %{} = object}),
    do: {:ehos_session, type, Map.delete(object, "spec")}

  defp without_spec(message), do: message

  defp grant(state, turn, pid, who),
    do: %{state | admitted: Map.put(state.admitted, turn, {Process.monitor(pid), pid, who})}

  defp holding?(state, who),
    do: Enum.any?(state.admitted, fn {_turn, {_m, _p, w}} -> w == who end)

  # A turn held is freed and the next caller admitted; a turn still queued leaves the queue; any
  # other, as one from before the watch started again, changes nothing.
  defp released(state, turn) do
    case Map.pop(state.admitted, turn) do
      {{monitor, _pid, _who}, admitted} ->
        _flushed = Process.demonitor(monitor, [:flush])
        next(%{state | admitted: admitted})

      {nil, _admitted} ->
        %{
          state
          | queue: :queue.filter(fn {_from, queued, _who} -> queued != turn end, state.queue)
        }
    end
  end

  defp next(%{decisions: decisions, admitted: admitted} = state)
       when map_size(admitted) >= decisions,
       do: state

  # The first caller queued that is alive and whose person holds no turn; those it passes over
  # keep their place.
  defp next(state) do
    {dead, live} = Enum.split_with(:queue.to_list(state.queue), &gone?/1)
    _dead = dead

    case Enum.split_while(live, fn {_from, _turn, who} -> holding?(state, who) end) do
      {passed, [{{pid, _tag} = from, turn, who} | rest]} ->
        GenServer.reply(from, :ok)
        grant(%{state | queue: :queue.from_list(passed ++ rest)}, turn, pid, who)

      {_all, []} ->
        %{state | queue: :queue.from_list(live)}
    end
  end

  defp gone?({{pid, _tag}, _turn, _who}), do: not Process.alive?(pid)

  # What the operator reports is taken in by a worker of the watch's, one piece at a time, in the
  # order it came: the database and the cluster's deletes can be slow, and the watch keeps
  # answering waiters and admitting decisions meanwhile.
  defp work(%{worker: worker}, fun), do: send(worker, {:work, fun})

  # One comparison at a time, from the list as it was when taken: a later pass brings a newer list,
  # so none waits behind another.
  defp reconciled(%{reconciling: true} = state, _objects, _listed_at), do: state

  #
  # #1686: each pass also ends the sessions whose person lost the right, whether or not the list
  # came, and apart from the comparison, so neither a cluster that does not answer nor an object
  # that fails the comparison holds it back.
  defp reconciled(state, objects, listed_at) do
    watch = self()

    _queued =
      work(state, fn ->
        try do
          _compared = objects && safely(fn -> DataAccess.reconcile(objects, listed_at) end)
          DataAccess.revoke_unheld()
        after
          send(watch, :reconciled)
        end
      end)

    %{state | reconciling: true}
  end

  # A plain process, not a Task: its crash would not be reported with the closure it ran, which
  # holds objects with their verifiers.
  defp start_worker, do: spawn_link(&worked/0)

  defp worked do
    receive do
      {:work, fun} ->
        _done = safely(fun)
        worked()
    end
  end

  # One failure to read or write the database, as when its pool is busy, stops nothing.
  defp safely(fun) do
    fun.()
  rescue
    exception ->
      Logger.warning("Taking in the sessions' state failed: #{inspect(exception.__struct__)}")
      :error
  catch
    :exit, _reason ->
      Logger.warning("Taking in the sessions' state failed: a call it made exited")
      :error
  end

  # A list of every object, which also catches what the watch missed, and the watch started when
  # it is not running.
  defp pass(state) do
    state =
      case Cluster.current().list_sessions() do
        {:ok, objects} ->
          names = MapSet.new(objects, &name_of/1)

          state
          |> reconciled(objects, DateTime.utc_now())
          |> then(&Enum.reduce(objects, &1, fn object, acc -> seen(acc, object) end))
          |> Map.update!(:seen, &Map.filter(&1, fn {name, _o} -> MapSet.member?(names, name) end))

        {:error, reason} ->
          Logger.warning("Listing the sessions failed: #{Ehos.Cluster.describe(reason)}")
          reconciled(state, nil, nil)
      end

    state |> watching() |> scheduled()
  end

  defp watching(%{watcher: nil} = state) do
    case Cluster.current().watch_sessions(self()) do
      {:ok, pid} ->
        %{state | watcher: pid}

      {:error, reason} ->
        Logger.warning("Watching the sessions failed: #{Ehos.Cluster.describe(reason)}")
        state
    end
  end

  defp watching(state), do: state

  defp scheduled(state) do
    delay = if state.waiters == %{}, do: state.interval, else: @waiting_interval
    %{state | timer: Process.send_after(self(), :pass, delay)}
  end

  # A request now waits: the next pass comes within the waiting interval.
  # A timer already fired has its pass in the mailbox, which schedules the next: none is added.
  defp soon(%{timer: timer} = state) when is_reference(timer) do
    case Process.read_timer(timer) do
      left when is_integer(left) and left > @waiting_interval ->
        sooner(state, Process.cancel_timer(timer))

      _soon_or_fired ->
        state
    end
  end

  defp soon(state), do: state

  defp sooner(state, false), do: state

  defp sooner(state, _left),
    do: %{state | timer: Process.send_after(self(), :pass, @waiting_interval)}

  defp seen(state, object) do
    name = name_of(object)
    conditions = get_in(object, ["status", "conditions"]) || []
    state = %{state | seen: Map.put(state.seen, name, conditions)}

    case outcome(conditions) do
      nil -> state
      outcome -> answered(state, name, outcome)
    end
  end

  defp answered(state, name, outcome) do
    for {from, timer} <- Map.get(state.waiters, name, []) do
      _cancelled = Process.cancel_timer(timer)
      GenServer.reply(from, outcome)
    end

    %{state | waiters: Map.delete(state.waiters, name)}
  end

  # The operator ends a session it cannot make (its deployment gone, its end past) without ever
  # applying its role: `Ended` is set before `RoleApplied` is ever `True` then.
  defp outcome(nil), do: nil

  defp outcome(conditions) do
    cond do
      ended = Enum.find(conditions, &(&1["type"] == "Ended")) ->
        {:ended, ended["reason"] || "Ended", ended["message"] || "The session ended."}

      Enum.any?(conditions, &(&1["type"] == "RoleApplied" and &1["status"] == "True")) ->
        :applied

      true ->
        nil
    end
  end

  defp name_of(object), do: get_in(object, ["metadata", "name"])
  defp role_of(object), do: get_in(object, ["spec", "role"])
end
