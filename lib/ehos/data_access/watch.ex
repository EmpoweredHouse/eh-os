defmodule Ehos.DataAccess.Watch do
  @moduledoc """
  One watch of the `EhosSession`s in `ehos-system`, on each governance node, that serves every
  request waiting there for a session's role (D-171, D-177), and keeps EHOS's sessions in step
  with what the operator reports (`Ehos.DataAccess.observed/1`, `Ehos.DataAccess.reconcile/1`).

  A request waits with `await/2`: the watch answers it once the operator says the role is
  applied, or that it ends, or after `wait`, 45 seconds unless given: longer than CloudNativePG's
  30-second requeue and than D-177's 30 seconds for 50 sessions opened together. Besides the
  watch's events, it lists the objects every `interval`, 10 seconds unless given, and every
  second while a request waits, so a change the watch missed is seen too. A watch that ends is
  started again at the next pass.

  Start options: `name`, `wait` and `interval`, in milliseconds.
  """

  use GenServer

  require Logger

  alias Ehos.DataAccess
  alias Ehos.DataAccess.Cluster

  @wait 45_000
  @interval 10_000
  @waiting_interval 1_000

  @typedoc "What a waiting request is answered."
  @type outcome ::
          {:applied, map()} | {:ended, reason :: String.t(), message :: String.t()} | :timeout

  @doc false
  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(opts),
    do: %{id: Keyword.get(opts, :name, __MODULE__), start: {__MODULE__, :start_link, [opts]}}

  @doc "Starts the watch, named `name` (`#{inspect(__MODULE__)}` unless given)."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    opts = Keyword.validate!(opts, name: __MODULE__, wait: @wait, interval: @interval)
    GenServer.start_link(__MODULE__, opts, name: opts[:name])
  end

  @doc """
  Waits for the session whose object is named `name`: `{:applied, object}` once its role is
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
      watcher: nil,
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

  @impl true
  def handle_info({:ehos_session, "DELETED", object}, state) do
    _gone = role_of(object) && DataAccess.gone(role_of(object))
    {:noreply, %{state | seen: Map.delete(state.seen, name_of(object))}}
  end

  def handle_info({:ehos_session, _type, object}, state) do
    :ok = DataAccess.observed(object)
    {:noreply, seen(state, object)}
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

  def handle_info({:EXIT, _pid, _reason}, state), do: {:noreply, state}

  # A list of every object, which also catches what the watch missed, and the watch started when
  # it is not running.
  defp pass(state) do
    state =
      case Cluster.current().list_sessions() do
        {:ok, objects} ->
          :ok = DataAccess.reconcile(objects)
          names = MapSet.new(objects, &name_of/1)

          objects
          |> Enum.reduce(state, &seen(&2, &1))
          |> Map.update!(:seen, &Map.filter(&1, fn {name, _o} -> MapSet.member?(names, name) end))

        {:error, reason} ->
          Logger.warning("Listing the sessions failed: #{Ehos.Cluster.describe(reason)}")
          state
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
  defp soon(%{timer: timer} = state) when is_reference(timer) do
    if Process.read_timer(timer) > @waiting_interval do
      _cancelled = Process.cancel_timer(timer)
      %{state | timer: Process.send_after(self(), :pass, @waiting_interval)}
    else
      state
    end
  end

  defp soon(state), do: state

  defp seen(state, object) do
    name = name_of(object)
    state = %{state | seen: Map.put(state.seen, name, object)}

    case outcome(object) do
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

  defp outcome(object) do
    conditions = get_in(object, ["status", "conditions"]) || []

    cond do
      ended = Enum.find(conditions, &(&1["type"] == "Ended")) ->
        {:ended, ended["reason"] || "Ended", ended["message"] || "The session ended."}

      Enum.any?(conditions, &(&1["type"] == "RoleApplied" and &1["status"] == "True")) ->
        {:applied, object}

      true ->
        nil
    end
  end

  defp name_of(object), do: get_in(object, ["metadata", "name"])
  defp role_of(object), do: get_in(object, ["spec", "role"])
end
