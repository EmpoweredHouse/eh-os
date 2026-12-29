defmodule Ehos.DomainFeed.Renderer do
  @moduledoc """
  Renders the domain feed's activations on a governance node (D-EI), apart from the poller that
  records them: after each activation's commit, which `Ehos.DomainFeed.notify/0` tells every
  node, and on its own timer, so that one recorded while no node heard it, or one that failed, is
  tried again. Each pass renders the oldest activation with no outcome, then the next, until none
  is left or one fails; a render runs in a task of its own, so what it raises or how long it runs
  never stops this process (`Ehos.DomainFeed.render_next/1`).

  At its start, and then on its timer until it succeeds once, it runs `backfill:`, a function
  that records the activations of the deployments active before the feed was, when it is given
  one. Takes also `name:`, `interval:`, in milliseconds (30 seconds), and the `opts` of
  `Ehos.DomainFeed.render_next/1`.
  """

  use GenServer

  require Logger

  alias Ehos.DomainFeed

  @interval 30_000
  # Activations rendered in one pass at most, so the process reads its mailbox between passes.
  @per_pass 100

  @doc "Starts the renderer, under `name:` (`Ehos.DomainFeed.Renderer`)."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @impl true
  def init(opts) do
    :ok = DomainFeed.subscribe()
    {backfill, opts} = Keyword.pop(opts, :backfill)
    interval = Keyword.get(opts, :interval, @interval)
    {:ok, %{opts: opts, interval: interval, backfill: backfill}, {:continue, :sweep}}
  end

  @impl true
  def handle_continue(:sweep, state), do: {:noreply, swept(state)}

  @impl true
  def handle_info({DomainFeed, :activated}, state), do: {:noreply, passed(state)}

  def handle_info(:sweep, state), do: {:noreply, swept(state)}

  defp swept(state) do
    _timer = Process.send_after(self(), :sweep, state.interval)
    passed(%{state | backfill: left(state.backfill)})
  end

  # The backfill still to run: none once it succeeded.
  defp left(nil), do: nil

  defp left(backfill) do
    _recorded = backfill.()
    nil
  rescue
    error ->
      Logger.error(
        "the domain feed could not record the deployments active before it: " <>
          Exception.message(error)
      )

      backfill
  end

  defp passed(state) do
    _passed = pass(state.opts, @per_pass)
    state
  end

  defp pass(_opts, 0), do: :more

  defp pass(opts, left) do
    case DomainFeed.render_next(opts) do
      :none -> :done
      {:retry, _reason} -> :retry
      {:rendered, _outcome} -> pass(opts, left - 1)
    end
  rescue
    # The database did not answer: the next pass tries again.
    error ->
      Logger.error("the domain feed could not render: " <> Exception.message(error))
      :error
  end
end
