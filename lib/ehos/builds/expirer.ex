defmodule Ehos.Builds.Expirer do
  @moduledoc """
  Removes builds no deployment names once they are due (D-146): every `interval` milliseconds,
  `Ehos.Builds.expire_due/2`, at most a hundred a pass, each its own decision, recorded as
  `build.expire` and made by the governance plane itself.

  One runs on each governance node, and none is special: each decision locks its build's row and
  asks again whether it is still due, so two nodes remove a build once. While no governance node
  runs, nothing is removed.

  Configured with `config :ehos, Ehos.Builds.Expirer`: `enabled` (the governance plane starts it
  when true) and `interval`, as `Ehos.Environments.Expirer` is.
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

  @doc "One pass, as the expirer makes it every interval. Returns each build's result, by id."
  @spec pass() :: [{Ecto.UUID.t(), term()}]
  def pass do
    results = Builds.expire_due()

    # Another node removing it first, or a deployment naming it meanwhile, is no failure.
    for {id, {:error, reason}} <- results, reason not in [:not_found, :not_due] do
      Logger.warning("The build #{id} was not removed: #{inspect(reason)}")
    end

    results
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
