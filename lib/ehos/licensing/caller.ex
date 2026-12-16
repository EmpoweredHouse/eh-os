defmodule Ehos.Licensing.Caller do
  @moduledoc """
  The process on each governance node that calls the license server when a call is due (D-212):
  a poll of a pending registration, at its interval, and the report, checked every minute. Each
  call is claimed under the calls' own lock, so of all nodes one makes it (`Ehos.Licensing.Report`,
  `Ehos.Licensing.Registration`). With no address of the license server, it calls nothing.

  A registration started on this node pokes it (`poke/1`), so its first poll comes after the
  interval rather than within the minute. A call that raises, the database away, is logged and
  tried at the next tick. In the tests the application does not start it; a test calls
  `Ehos.Licensing.Report.run/3` and `Ehos.Licensing.Registration.poll/3` itself.
  """

  use GenServer

  require Logger

  alias Ehos.Clock
  alias Ehos.Licensing.{Registration, Report, Server}

  @tick_ms :timer.minutes(1)

  @doc """
  Starts the node's process. Options: `name:`, `#{inspect(__MODULE__)}` by default; `client:`,
  the options each call gives `Ehos.Licensing.Client`.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    opts = Keyword.validate!(opts, name: __MODULE__, client: [])
    GenServer.start_link(__MODULE__, opts, name: opts[:name])
  end

  @doc "Asks the process `name` to look for a due call now. Nothing happens when it is not started."
  @spec poke(GenServer.name()) :: :ok
  def poke(name \\ __MODULE__), do: GenServer.cast(name, :tick)

  @impl true
  def init(opts), do: {:ok, %{client: opts[:client], timer: schedule(nil, @tick_ms)}}

  @impl true
  def handle_cast(:tick, state), do: {:noreply, ticked(state)}

  @impl true
  def handle_info(:tick, state), do: {:noreply, ticked(state)}

  defp ticked(state) do
    next_ms =
      case Server.current().address() do
        nil -> @tick_ms
        server -> called(server, state.client)
      end

    %{state | timer: schedule(state.timer, next_ms)}
  end

  # Each call is tried on its own, so a poll that raises holds back no report.
  defp called(server, client) do
    now = Clock.unix_now()
    poll = tried(fn -> Registration.poll(server, now, client) end)
    _report = tried(fn -> Report.run(server, now, client) end)

    case poll do
      {:wait, seconds} -> min(:timer.seconds(seconds), @tick_ms)
      _other -> @tick_ms
    end
  end

  defp tried(call) do
    call.()
  rescue
    exception ->
      Logger.warning("A call to the license server failed: #{inspect(exception.__struct__)}")
      :failed
  end

  defp schedule(timer, ms) do
    _ = if timer, do: Process.cancel_timer(timer)
    Process.send_after(self(), :tick, ms)
  end
end
