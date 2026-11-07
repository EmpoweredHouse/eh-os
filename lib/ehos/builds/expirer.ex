defmodule Ehos.Builds.Expirer do
  @moduledoc """
  Removes builds no deployment names once they are due (D-146): every `interval` milliseconds,
  `Ehos.Builds.expire_due/2`, a hundred at a time while a page is full, for at most a minute,
  each its own decision, recorded as `build.expire` and made by the governance plane itself.

  One runs on each governance node, and none is special: a node takes a build only while no other
  node is removing it, and asks again whether it is still due, so two nodes share the work and
  remove a build once. While no governance node runs, nothing is removed.

  Configured with `config :ehos, Ehos.Builds.Expirer`: `enabled` (the governance plane starts it
  when true) and `interval`, as `Ehos.EnvironmentLifecycle.Expirer` is.
  """

  use GenServer

  require Logger

  alias Ehos.Builds

  @defaults [enabled: true, interval: :timer.minutes(10)]

  @doc "Whether the governance plane starts the expirer on this node."
  @spec enabled?() :: boolean()
  def enabled?, do: Keyword.fetch!(config(), :enabled)

  @doc "Starts the expirer. `opts` override the configured `interval`."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc """
  One pass, as the expirer makes it every interval: what is due, a page at a time for at most a
  minute. Returns each build's result, by id; one that raised is logged, and the pass goes on.
  """
  @spec pass() :: [{Ecto.UUID.t(), term()}]
  def pass do
    Builds.expire_due(Ehos.Clock.current().utc_now(), expire: &expire/2)
  end

  # Another node removing it, or one removed already, is no failure, and is not logged.
  defp expire(id, now) do
    case Builds.expire(id, now) do
      {:error, reason} = refused when reason not in [:taken, :not_found, :not_due] ->
        Logger.warning("The build #{id} was not removed: #{inspect(reason)}")
        refused

      result ->
        result
    end
  rescue
    error ->
      Logger.error("The build #{id} was not removed: #{Exception.message(error)}")
      {:error, :raised}
  end

  @impl true
  def init(opts) do
    opts = Keyword.merge(config(), opts)
    {:ok, schedule(opts)}
  end

  @impl true
  def handle_info(:pass, opts) do
    _results = pass()
    {:noreply, schedule(opts)}
  end

  defp schedule(opts) do
    _timer = Process.send_after(self(), :pass, Keyword.fetch!(opts, :interval))
    opts
  end

  defp config, do: Keyword.merge(@defaults, Application.get_env(:ehos, __MODULE__, []))
end
