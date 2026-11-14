defmodule Ehos.Keeper.Instance do
  @moduledoc """
  Keeps one data instance: every `interval`, it resolves the instance's headless Service (D-178),
  holds one connection to each pod it answers and closes those to pods that are gone, then sweeps
  every pod at once (`Ehos.Keeper.Postgres`).

  Each pod's sweep runs in a task of its own, bounded by the settings' statement time, so a pod
  that hangs holds no other pod and no later sweep. A name that does not resolve leaves the
  connections as they are, and is logged.
  """

  use GenServer

  require Logger

  alias Ehos.Keeper.{Pods, Postgres, Settings}

  @typedoc "An instance's state: its name, the settings, and a connection per pod's address."
  @type state :: %{
          instance: String.t(),
          settings: Settings.t(),
          pods: module(),
          postgres: module(),
          conns: %{:inet.ip4_address() => pid()}
        }

  @doc """
  Starts the process for `:instance`, with `:settings` (`Ehos.Keeper.Settings`), and `:name`.
  `:pods` and `:postgres` are the collaborators, each defaulting to its compiled implementation.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name)
    GenServer.start_link(__MODULE__, opts, if(name, do: [name: name], else: []))
  end

  @doc "Runs one pass now and answers what each pod's sweep gave, by address."
  @spec sweep(GenServer.server()) :: %{
          :inet.ip4_address() => {:ok, Postgres.swept()} | {:error, String.t()}
        }
  # A pass is bounded: DNS's wait, then each pod's sweep at once.
  def sweep(server), do: GenServer.call(server, :sweep, 30_000)

  @impl true
  def init(opts) do
    # A pod's connection that stops is forgotten, and made again at the next pass.
    Process.flag(:trap_exit, true)

    state = %{
      instance: Keyword.fetch!(opts, :instance),
      settings: Keyword.fetch!(opts, :settings),
      pods: Keyword.get(opts, :pods, Pods.current()),
      postgres: Keyword.get(opts, :postgres, Postgres.current()),
      conns: %{}
    }

    {:ok, state, {:continue, :schedule}}
  end

  @impl true
  def handle_continue(:schedule, state) do
    Process.send_after(self(), :sweep, state.settings.interval)
    {:noreply, state}
  end

  @impl true
  def handle_info(:sweep, state) do
    {_results, state} = pass(state)
    {:noreply, state, {:continue, :schedule}}
  end

  def handle_info({:EXIT, pid, _reason}, state) do
    {:noreply, %{state | conns: Map.reject(state.conns, fn {_address, conn} -> conn == pid end)}}
  end

  @impl true
  def handle_call(:sweep, _from, state) do
    {results, state} = pass(state)
    {:reply, results, state}
  end

  @impl true
  def terminate(_reason, state) do
    Enum.each(state.conns, fn {_address, conn} -> state.postgres.close(conn) end)
  end

  defp pass(state) do
    state = connected(state)
    {swept(state), state}
  end

  # The connections, made again from what the Service answers now.
  defp connected(state) do
    case state.pods.addresses(Settings.pods_service(state.instance)) do
      {:ok, addresses} ->
        kept = Map.take(state.conns, addresses)

        state.conns
        |> Map.drop(addresses)
        |> Enum.each(fn {_address, conn} -> state.postgres.close(conn) end)

        %{state | conns: Enum.reduce(addresses -- Map.keys(kept), kept, &opened(&1, &2, state))}

      {:error, reason} ->
        Logger.warning(
          "The keeper cannot resolve #{Settings.pods_service(state.instance)}: #{reason}; " <>
            "it keeps the instance #{state.instance}'s connections as they are (D-178)."
        )

        state
    end
  end

  defp opened(address, conns, state) do
    target = %{
      address: address,
      server_name: Settings.server_name(state.instance),
      certificate_dir: Settings.certificate_dir(state.settings, state.instance),
      connect_timeout: state.settings.connect_timeout
    }

    case state.postgres.connect(target) do
      {:ok, conn} ->
        Map.put(conns, address, conn)

      {:error, message} ->
        Logger.warning(
          "The keeper cannot connect to #{state.instance} at #{:inet.ntoa(address)}: #{message}"
        )

        conns
    end
  end

  defp swept(state) do
    timeout = state.settings.statement_timeout

    state.conns
    |> Task.async_stream(
      fn {_address, conn} -> state.postgres.sweep(conn, timeout) end,
      # A statement is bounded by its own time; the task is bounded past the sweep's three
      # statements and one DROP OWNED BY, as the operator lends ehos_keeper one role at a time. A
      # pass that has more to drop may be cut short; what it dropped stays dropped, and the next
      # pass drops the rest.
      timeout: 4 * timeout + 1_000,
      on_timeout: :kill_task,
      # Every pod at once, whatever the node's schedulers.
      max_concurrency: max(map_size(state.conns), 1),
      ordered: true
    )
    |> Enum.zip(state.conns)
    |> Map.new(fn {result, {address, _conn}} -> {address, reported(result, address, state)} end)
  end

  defp reported({:ok, {:ok, swept} = result}, address, state) do
    for %{pid: pid, role: role} <- swept.ended do
      Logger.info(
        "The keeper ended the connection #{pid} of #{role || "a role that is gone"} on " <>
          "#{state.instance} at #{:inet.ntoa(address)} (D-171)."
      )
    end

    for role <- swept.dropped do
      Logger.info("The keeper dropped what #{role} owned on #{state.instance} (D-171).")
    end

    result
  end

  defp reported({:ok, {:error, message}}, address, state), do: failed(message, address, state)
  defp reported({:exit, :timeout}, address, state), do: failed("it timed out", address, state)

  defp reported({:exit, reason}, address, state),
    do: failed("it stopped: #{inspect(reason)}", address, state)

  defp failed(message, address, state) do
    Logger.warning(
      "The keeper's sweep of #{state.instance} at #{:inet.ntoa(address)} failed: #{message}"
    )

    {:error, message}
  end
end
