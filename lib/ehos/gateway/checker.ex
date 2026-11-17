defmodule Ehos.Gateway.Checker do
  @moduledoc """
  The replica's check, every fifteen seconds (D-149): it reports the tunnels open here and those
  closed since its last check to the governance plane, closes the tunnels of each session the
  answer names, with the session's end reason (D-179's 4001), and forgets the closes the answer
  acknowledged. A close is reported again at every check until it is acknowledged; at most 2000
  wait, and a slot whose close is not kept is released when a report leaves its tunnel out.

  While the governance plane does not answer, the tunnels open here stay open, each to the end it
  was given when it was resolved; new tunnels are refused then, since resolving one needs an
  answer too.
  """

  use GenServer

  require Logger

  alias Ehos.Gateway.{Governance, Tunnels}

  @interval :timer.seconds(15)
  # Ehos.Gateway.Settings' bound on a pod's tunnels: entries of one check, and a share kept for
  # closes however many tunnels are open, so the closes waiting for an answer cannot grow without
  # bound. At most 2500 entries of about 100 bytes, within the 512 KB the governance plane takes.
  @most 2_000
  @closes_reserved 500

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
  def closed(server, tunnel, session),
    do: GenServer.cast(server, {:closed, tunnel, session})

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
  # The closes waiting for an answer are bounded: past the bound one is not kept, and its slot is
  # released all the same, when a report leaves the tunnel out or when the slot lapses.
  def handle_cast({:closed, _tunnel, _session}, state) when map_size(state.closed) >= @most,
    do: {:noreply, state}

  def handle_cast({:closed, tunnel, session}, state),
    do: {:noreply, %{state | closed: Map.put(state.closed, tunnel, session)}}

  @impl true
  def handle_info(:check, state) do
    Process.send_after(self(), :check, state.interval)
    {:noreply, checked(state)}
  end

  defp checked(state) do
    # When the report was taken, by this pod's clock, before its tunnels are read: the governance
    # plane orders this replica's reports by it.
    as_of = DateTime.utc_now()

    # A tunnel closing as the report is taken is still registered: its close is reported, not it.
    open =
      for {tunnel, session} <- Tunnels.open(state.tunnels),
          not Map.has_key?(state.closed, tunnel),
          do: %{tunnel: tunnel, session: session}

    # The body stays within what the governance plane takes; a close left out goes at a later
    # check, and its slot is released in any case once a check leaves the tunnel out.
    closed =
      state.closed
      |> Enum.take(max(@most - length(open), @closes_reserved))
      |> Enum.map(fn {tunnel, session} -> %{tunnel: tunnel, session: session} end)

    case Governance.current().check(state.settings, open, closed, as_of) do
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
