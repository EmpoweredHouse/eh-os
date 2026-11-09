defmodule Ehos.Domains.Checker do
  @moduledoc """
  Moves the mapped domains on (D-155): every `interval` milliseconds, `Ehos.Domains.check_due/1`
  checks the DNS of those whose check is due, then `Ehos.Domains.advance/0` moves on those that
  what the operator reported moves.

  One runs on each governance node, and none is special: each check is claimed in the database
  before it runs, so a mapping is checked by one node at a time, and a move is made only while the
  mapping is as it was read.

  The first pass is at a random moment within `first_within` of its start, so nodes that start
  together do not ask at once; then every `interval`, thirty seconds unless given. Both are start
  options, as is `name`. Whether the governance plane starts it is `Ehos.Application`'s `starts:`,
  which only development, the conformance build and the tests turn off.
  """

  use GenServer

  require Logger

  alias Ehos.Domains

  @interval :timer.seconds(30)
  @first_within :timer.seconds(30)

  @doc "Starts the checker. Options: `interval` and `first_within`, in milliseconds, and `name`."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc """
  One pass, as the checker makes it every interval: how many mappings it checked and moved on, or
  `:failed` when the pass raised, which is logged; the next pass checks again.
  """
  @spec pass() :: non_neg_integer() | :failed
  def pass do
    case {guarded("checked", &Domains.check_due/0), guarded("moved on", &Domains.advance/0)} do
      {checked, moved} when is_integer(checked) and is_integer(moved) -> checked + moved
      _failed -> :failed
    end
  end

  # Each half runs whatever the other raised: a check that fails never stops the moves.
  defp guarded(what, half) do
    half.()
  rescue
    error ->
      Logger.error("The mapped domains were not #{what}: #{Exception.message(error)}")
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
