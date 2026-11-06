defmodule Ehos.Installation.Domain.Checker do
  @moduledoc """
  Checks the company's DNS records once a day (D-158, D-162): every `interval` milliseconds,
  `Ehos.Installation.Domain.check_due/0`, which checks when the last check is a day old.

  One runs on each governance node, and none is special: the last check is in the database, so a
  node that finds it recent checks nothing, and two nodes that find it old at the same moment each
  check once. On an installation without public certificates, or without the records' values, it
  checks nothing.

  The first pass is at a random moment within `first_within` of its start, five minutes unless
  given, so a new installation is checked soon and nodes that start together do not ask at once;
  then every `interval`, an hour unless given. Both are start options. Whether the governance plane
  starts it is `config :ehos, Ehos.Installation.Domain.Checker, enabled: …`, which only development
  and the tests turn off.
  """

  use GenServer

  require Logger

  alias Ehos.Installation.Domain

  @interval :timer.hours(1)
  @first_within :timer.minutes(5)

  @doc "Whether the governance plane starts the checker on this node."
  @spec enabled?() :: boolean()
  def enabled?, do: :ehos |> Application.get_env(__MODULE__, []) |> Keyword.get(:enabled, true)

  @doc "Starts the checker. Options: `interval` and `first_within`, in milliseconds, and `name`."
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
    interval = Keyword.get(opts, :interval, @interval)
    first_within = Keyword.get(opts, :first_within, @first_within)
    _timer = Process.send_after(self(), :pass, :rand.uniform(max(first_within, 1)))
    {:ok, interval}
  end

  @impl true
  def handle_info(:pass, interval) do
    _result = pass()
    _timer = Process.send_after(self(), :pass, interval)
    {:noreply, interval}
  end
end
