defmodule Ehos.Operator.Taken do
  @moduledoc """
  Keeps which EHOS objects a pass holds now, for `Ehos.Operator.OneAtATime`, and which another
  pass found taken meanwhile.

  It monitors the passes that took an object, so one that crashes gives it back; a mark it held is
  then left to the periodic reconciliation. Only one replica of the operator acts at a time (the
  leader-election lease), so this is the node's own.
  """

  use GenServer

  @doc "Starts the process."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc """
  Takes `key` for the calling process: `:taken`, `:held_already` when it holds it, or `:busy`
  when another does, which marks it to be passed over again.
  """
  @spec take(term()) :: :taken | :held_already | :busy
  def take(key), do: GenServer.call(__MODULE__, {:take, key, self()})

  @doc "Gives `key` back: `:again` when a pass marked it meanwhile, `:done` otherwise."
  @spec give_back(term()) :: :again | :done
  def give_back(key), do: GenServer.call(__MODULE__, {:give_back, key, self()})

  @impl GenServer
  def init(:ok), do: {:ok, %{}}

  @impl GenServer
  def handle_call({:take, key, pid}, _from, taken) do
    case taken do
      %{^key => %{pid: ^pid}} ->
        {:reply, :held_already, taken}

      %{^key => holder} ->
        {:reply, :busy, Map.put(taken, key, %{holder | again: true})}

      %{} ->
        holder = %{pid: pid, ref: Process.monitor(pid), again: false}
        {:reply, :taken, Map.put(taken, key, holder)}
    end
  end

  def handle_call({:give_back, key, pid}, _from, taken) do
    case Map.fetch(taken, key) do
      {:ok, %{pid: ^pid, ref: ref, again: again}} ->
        Process.demonitor(ref, [:flush])
        {:reply, if(again, do: :again, else: :done), Map.delete(taken, key)}

      _not_held ->
        {:reply, :done, taken}
    end
  end

  @impl GenServer
  def handle_info({:DOWN, ref, :process, _pid, _reason}, taken),
    do: {:noreply, taken |> Enum.reject(fn {_key, holder} -> holder.ref == ref end) |> Map.new()}
end
