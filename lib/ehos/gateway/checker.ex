defmodule Ehos.Gateway.Checker do
  @moduledoc """
  The replica's check, every fifteen seconds (D-149): it reports the tunnels open here and those
  closed since its last check to the governance plane, closes the tunnels of each session the
  answer names, with the session's end reason (D-179's 4001), and forgets the closes the answer
  acknowledged. A close is reported again at every check until it is acknowledged; at most 2000
  wait, and a slot whose close is not kept is released when a report leaves its tunnel out.

  A tunnel whose instance closed its connection asks whether its session has ended (`ask/2`):
  the check is brought forward, once for every question that comes within a fifth of a second,
  as an instance's restart closes many tunnels at once, and never to less than a second after
  the last check ended, as each check locks every session with a tunnel here. A tunnel whose session the answer names
  closes as any other with the end reason; every other one asking is told `:not_ended`, also when
  the governance plane does not answer.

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
  # How long a question waits for others before the check it brings forward runs, and the least
  # time from one check's end to the next one brought forward: each check locks every session
  # with a tunnel here, and any client can make its instance close its connection.
  @ask_delay 200
  @spacing 1_000

  @doc """
  Starts the check. Options: `settings:`, the gateway's; `interval:` in milliseconds, fifteen
  seconds unless given; `ask_delay:`, how long in milliseconds a question waits for others before
  its check runs, 200 unless given; `spacing:`, the least time in milliseconds from one check's
  end to the next one brought forward, 1000 unless given; `tunnels:`, the registry of the tunnels open here; `name:`,
  this module's unless given.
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

  @doc """
  Asks, for the calling tunnel, whether `session` has ended, at a check brought forward. The
  answer is a message to the caller: `{:session_ended, reason}` when it has, `:not_ended`
  otherwise, also when the governance plane does not answer.
  """
  @spec ask(GenServer.server(), String.t()) :: :ok
  def ask(server, session), do: GenServer.cast(server, {:ask, self(), session})

  @impl true
  def init(opts) do
    state = %{
      settings: Keyword.fetch!(opts, :settings),
      interval: Keyword.get(opts, :interval, @interval),
      ask_delay: Keyword.get(opts, :ask_delay, @ask_delay),
      spacing: Keyword.get(opts, :spacing, @spacing),
      last_check: nil,
      tunnels: Keyword.get(opts, :tunnels, Tunnels),
      closed: %{},
      asking: %{},
      early: nil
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

  # The questions that come before the check runs share it; one that comes while a check waits
  # for its answer brings the next one forward.
  def handle_cast({:ask, tunnel, session}, state) do
    early =
      state.early ||
        Process.send_after(self(), :early_check, max(state.ask_delay, spacing_left(state)))

    {:noreply, %{state | asking: Map.put(state.asking, tunnel, session), early: early}}
  end

  @impl true
  def handle_info(:check, state) do
    Process.send_after(self(), :check, state.interval)
    {:noreply, checked(state)}
  end

  # The interval's check may have answered every question already.
  def handle_info(:early_check, state) when map_size(state.asking) == 0,
    do: {:noreply, %{state | early: nil}}

  # The interval's check may have run since the timer was set, and questions come after it.
  def handle_info(:early_check, state) do
    case spacing_left(state) do
      0 -> {:noreply, checked(%{state | early: nil})}
      left -> {:noreply, %{state | early: Process.send_after(self(), :early_check, left)}}
    end
  end

  defp spacing_left(%{last_check: nil}), do: 0
  defp spacing_left(state), do: max(state.last_check + state.spacing - now(), 0)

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

        answered(%{state | closed: Map.drop(state.closed, acknowledged)}, close)

      {:error, :unavailable} ->
        Logger.warning(
          "The governance plane did not answer the gateway's check: open tunnels stay to their end, new ones are refused"
        )

        answered(state, [])
    end
  end

  # A tunnel asking is still registered, so a session the answer closes was told to it with its
  # reason; each other one asking is told its session has not ended.
  defp answered(state, close) do
    ending = MapSet.new(close, fn {session, _reason} -> session end)

    for {tunnel, session} <- state.asking,
        not MapSet.member?(ending, session),
        do: send(tunnel, :not_ended)

    %{state | asking: %{}, last_check: now()}
  end

  defp now, do: System.monotonic_time(:millisecond)
end
