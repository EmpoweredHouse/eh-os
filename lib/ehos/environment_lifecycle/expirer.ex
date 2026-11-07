defmodule Ehos.EnvironmentLifecycle.Expirer do
  @moduledoc """
  Takes down ephemeral environments past their expiry (D-98, D-100): every `interval`
  milliseconds, `Ehos.EnvironmentLifecycle.expire_due/1`, each environment its own decision,
  recorded as `environment.expire` and made by the governance plane itself.

  One runs on each governance node, and none is special: each decision locks its environment's row
  and asks again whether it is still due, so two nodes take one down once, and one extended
  meanwhile is left. An environment whose teardown the cluster refused stays, and the next pass
  tries again. While no governance node runs, nothing expires; what is running keeps running (P-7).

  A pass rather than a job scheduled for each expiry: the expiry is in the row, an extension only
  changes it, and a pass cannot lose one (D-98).

  Configured with `config :ehos, Ehos.EnvironmentLifecycle.Expirer`: `enabled` (the governance
  plane starts it when true) and `interval`.
  """

  use GenServer

  require Logger

  alias Ehos.EnvironmentLifecycle

  @defaults [enabled: true, interval: :timer.minutes(1)]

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
  One pass, as the expirer makes it every interval: every environment due taken down. Returns each
  one's result, by name, and logs those refused.
  """
  @spec pass() :: [{String.t(), term()}]
  def pass do
    results = EnvironmentLifecycle.expire_due()

    for {name, {:error, reason}} <- results do
      Logger.warning("The ephemeral environment #{name} was not taken down: #{inspect(reason)}")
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
