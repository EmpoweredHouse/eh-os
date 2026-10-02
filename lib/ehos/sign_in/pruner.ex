defmodule Ehos.SignIn.Pruner do
  @moduledoc """
  Forgets ended sign-in sessions on a schedule (#129): `Ehos.SignIn.prune_ended_sessions/0`, a
  minute or less after the node starts and then `interval` milliseconds after each pass, so
  `sign_in_ended_sessions` holds about twelve hours of sign-outs whether or not any client
  exchanges a code. The first pass comes soon, at a random moment, so nodes that restart more
  often than the interval still prune, and not all at once.

  It runs apart from the requests that end sessions, and outside any transaction: a sign-out, a
  password change or a disabling, which end sessions inside the console's own transactions, never
  fails because of it. One runs on each governance node; their deletes skip the rows another
  holds, so two passes never wait on each other. A pass the database does not answer is logged,
  and the next one deletes what it left.

  Configured with `config :ehos, Ehos.SignIn.Pruner`: `enabled` (the governance plane starts it
  when true), `interval` and `first_within`.
  """

  use GenServer

  require Logger

  alias Ehos.SignIn

  @defaults [enabled: true, interval: :timer.minutes(15), first_within: :timer.minutes(1)]

  @doc "Whether the governance plane starts the pruner on this node."
  @spec enabled?() :: boolean()
  def enabled?, do: Keyword.fetch!(config(), :enabled)

  @doc """
  Starts the pruner. `opts` override the configured `interval` and `first_within`, the bound on
  the first pass's delay; `prune` replaces the function a pass calls, for tests.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @impl true
  def init(opts) do
    opts =
      config() |> Keyword.merge(opts) |> Keyword.put_new(:prune, &SignIn.prune_ended_sessions/0)

    first =
      :rand.uniform(min(Keyword.fetch!(opts, :interval), Keyword.fetch!(opts, :first_within)))

    _timer = Process.send_after(self(), :pass, first)
    {:ok, opts}
  end

  @impl true
  def handle_info(:pass, opts) do
    try do
      :ok = Keyword.fetch!(opts, :prune).()
    rescue
      error in [DBConnection.ConnectionError, Postgrex.Error] ->
        Logger.warning("ended sign-in sessions could not be pruned: #{Exception.message(error)}")
    end

    {:noreply, schedule(opts)}
  end

  defp schedule(opts) do
    _timer = Process.send_after(self(), :pass, Keyword.fetch!(opts, :interval))
    opts
  end

  defp config, do: Keyword.merge(@defaults, Application.get_env(:ehos, __MODULE__, []))
end
