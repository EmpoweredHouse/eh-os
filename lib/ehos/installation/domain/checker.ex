defmodule Ehos.Installation.Domain.Checker do
  @moduledoc """
  Checks the company's DNS records once a day (D-158, D-162): every `interval` milliseconds,
  `Ehos.Installation.Domain.check_due/0`, which checks when the last check is a day old.

  One runs on each governance node, and none is special: the last check is in the database, so a
  node that finds it recent checks nothing, and two nodes that find it old at the same moment each
  check once. On an installation without public certificates, or without the records' values, it
  checks nothing.

  Configured with `config :ehos, Ehos.Installation.Domain.Checker`: `enabled` (the governance plane
  starts it when true) and `interval`, as `Ehos.Builds.Expirer` is.
  """

  use GenServer

  require Logger

  alias Ehos.Installation.Domain

  @defaults [enabled: true, interval: :timer.hours(1)]

  @doc "Whether the governance plane starts the checker on this node."
  @spec enabled?() :: boolean()
  def enabled?, do: Keyword.fetch!(config(), :enabled)

  @doc "Starts the checker. `opts` override the configured `interval`."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc """
  One pass, as the checker makes it every interval. A check that raises is logged, and the next
  pass checks again.
  """
  @spec pass() :: :checked | :not_due | :failed
  def pass do
    Domain.check_due()
  rescue
    error ->
      Logger.error("The DNS records were not checked: #{Exception.message(error)}")
      :failed
  end

  @impl true
  def init(opts) do
    opts = Keyword.merge(config(), opts)
    {:ok, schedule(opts)}
  end

  @impl true
  def handle_info(:pass, opts) do
    _result = pass()
    {:noreply, schedule(opts)}
  end

  defp schedule(opts) do
    _timer = Process.send_after(self(), :pass, Keyword.fetch!(opts, :interval))
    opts
  end

  defp config, do: Keyword.merge(@defaults, Application.get_env(:ehos, __MODULE__, []))
end
