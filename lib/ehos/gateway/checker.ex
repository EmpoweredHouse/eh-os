defmodule Ehos.Gateway.Checker do
  @moduledoc """
  The replica's check, every fifteen seconds (D-149): it reports the tunnels open here and those
  closed since its last check to the governance plane, closes the tunnels of each session the
  answer names, with the session's end reason (D-179's 4001), and forgets the closes the answer
  acknowledged. A close is reported again at every check until it is acknowledged.

  While the governance plane does not answer, the tunnels open here stay open, each to the end it
  was given when it was resolved; new tunnels are refused then, since resolving one needs an
  answer too.
  """

  use GenServer

  require Logger

  alias Ehos.Gateway.{Governance, Tunnels}

  @interval :timer.seconds(15)

  @doc """
  Starts the check. Options: `settings:`, the gateway's; `interval:` in milliseconds, fifteen
  seconds unless given; `name:`, this module's unless given.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc "Takes in that the tunnel `tunnel` of `session` closed here, for the next check to report."
  @spec closed(GenServer.server(), String.t(), String.t()) :: :ok
  def closed(server \\ __MODULE__, tunnel, session),
    do: GenServer.cast(server, {:closed, tunnel, session})

  @doc "Runs a check now, and answers once it is done, as a test asks."
  @spec check_now(GenServer.server()) :: :ok
  def check_now(server \\ __MODULE__), do: GenServer.call(server, :check)

  @impl true
  def init(opts) do
    state = %{
      settings: Keyword.fetch!(opts, :settings),
      interval: Keyword.get(opts, :interval, @interval),
      tunnels: Keyword.get(opts, :tunnels, Tunnels),
      closed: %{}
    }

    Process.send_after(self(), :check, state.interval)
    {:ok, state}
  end

  @impl true
  def handle_cast({:closed, tunnel, session}, state),
    do: {:noreply, %{state | closed: Map.put(state.closed, tunnel, session)}}

  @impl true
  def handle_call(:check, _from, state), do: {:reply, :ok, checked(state)}

  @impl true
  def handle_info(:check, state) do
    Process.send_after(self(), :check, state.interval)
    {:noreply, checked(state)}
  end

  defp checked(state) do
    open =
      for {tunnel, session} <- Tunnels.open(state.tunnels),
          do: %{tunnel: tunnel, session: session}

    closed = for {tunnel, session} <- state.closed, do: %{tunnel: tunnel, session: session}

    case Governance.current().check(state.settings, open, closed) do
      {:ok, %{close: close, acknowledged: acknowledged}} ->
        Enum.each(close, fn {session, reason} ->
          Tunnels.end_session(state.tunnels, session, reason)
        end)

        %{state | closed: Map.drop(state.closed, acknowledged)}

      {:error, :unavailable} ->
        Logger.warning(
          "The governance plane did not answer the gateway's check: open tunnels stay to their end, new ones are refused"
        )

        state
    end
  end
end
