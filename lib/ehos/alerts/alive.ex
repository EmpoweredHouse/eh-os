defmodule Ehos.Alerts.Alive do
  @moduledoc """
  Writes each minute that this server of the governance plane is alive (D-263). A process of its
  own, so a relay that is slow to take a mail never makes the server look gone.

  It takes the `server` it writes for (its `id`, `pod` and `started_at`), its `interval` (a minute)
  and its `name` as start options.
  """

  use GenServer

  require Logger

  alias Ehos.Alerts.Servers
  alias Ehos.Clock

  @defaults [interval: :timer.minutes(1)]

  @doc "Starts the writer for the server `opts[:server]`."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @impl true
  def init(opts) do
    opts = Keyword.merge(@defaults, opts)

    state = {Keyword.fetch!(opts, :server), Keyword.fetch!(opts, :interval)}
    {:ok, state, {:continue, :alive}}
  end

  @impl true
  def handle_continue(:alive, state), do: alive(state)

  @impl true
  def handle_info(:alive, state), do: alive(state)

  defp alive({server, interval} = state) do
    write(server)
    _timer = Process.send_after(self(), :alive, interval)
    {:noreply, state}
  end

  # A database that does not answer is asked again in a minute; the gap stays in the row.
  defp write(server) do
    Servers.alive(server, Clock.current().utc_now())
  rescue
    exception ->
      Logger.warning("EHOS did not write that it is alive: #{inspect(exception.__struct__)}")
  end
end
