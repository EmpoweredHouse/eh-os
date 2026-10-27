defmodule Ehos.SignIn.Pruner do
  @moduledoc """
  Forgets what sign-in no longer needs, on a schedule (#129, #138, #162): ended sessions
  (`Ehos.SignIn.prune_ended_sessions/0`), expired authorization codes
  (`Ehos.SignIn.CodeStore.prune/0`), expired refresh tokens (`Ehos.SignIn.RefreshStore.prune/0`)
  and used client assertions that expired (`Ehos.SignIn.Token.prune_client_assertions/0`), and
  the keys of mail calls past their day (`Ehos.Mail.IdempotencyKeys.prune/0`, D-147), a minute
  or less after the node starts and then `interval` milliseconds after each pass. Each table then
  holds what it must keep and about one interval more, whether or not anyone signs in.
  The first pass comes soon, at a random moment, so nodes that restart more often than the
  interval still prune, and not all at once.

  It runs apart from the requests that write those rows, and outside any transaction: a sign-out,
  an authorization, a code exchange or a renewal never fails because of it, after it has issued
  something, nor waits on another request's delete. One runs on each governance node; their
  deletes skip the rows another holds, so two passes never wait on each other, and delete in
  batches (`Ehos.SignIn.Prune`), so a long backlog still shrinks. A store whose prune raises is
  logged, the stores after it are still pruned, and the next pass prunes it again.

  Configured with `config :ehos, Ehos.SignIn.Pruner`: `enabled` (the governance plane starts it
  when true), `interval` and `first_within`. Nothing else prunes these tables, the used client
  assertions included, which no token request deletes any more: while no node's pruner runs, all
  five grow.
  """

  use GenServer

  require Logger

  alias Ehos.Mail.IdempotencyKeys
  alias Ehos.SignIn
  alias Ehos.SignIn.{CodeStore, RefreshStore, Token}

  @defaults [enabled: true, interval: :timer.minutes(15), first_within: :timer.minutes(1)]

  @doc "Whether the governance plane starts the pruner on this node."
  @spec enabled?() :: boolean()
  def enabled?, do: Keyword.fetch!(config(), :enabled)

  @doc """
  Starts the pruner. `opts` override the configured `interval` and `first_within`, the bound on
  the first pass's delay; `prunes` replaces what a pass prunes, a list of `{what, function}`, for
  tests.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @impl true
  def init(opts) do
    opts = config() |> Keyword.merge(opts) |> Keyword.put_new_lazy(:prunes, &prunes/0)

    first =
      :rand.uniform(min(Keyword.fetch!(opts, :interval), Keyword.fetch!(opts, :first_within)))

    _timer = Process.send_after(self(), :pass, first)
    {:ok, opts}
  end

  @impl true
  def handle_info(:pass, opts) do
    Enum.each(Keyword.fetch!(opts, :prunes), &prune/1)
    {:noreply, schedule(opts)}
  end

  # Any exception, not the database's alone: one store's fault must not keep the others unpruned.
  # The database's are expected now and then; any other is a defect, logged with where it arose.
  defp prune({what, prune}) do
    :ok = prune.()
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      Logger.warning("#{what} could not be pruned: #{Exception.message(error)}")

    error ->
      Logger.error(
        "#{what} could not be pruned: " <> Exception.format(:error, error, __STACKTRACE__)
      )
  end

  defp prunes,
    do: [
      {"ended sign-in sessions", &SignIn.prune_ended_sessions/0},
      {"sign-in codes", &CodeStore.prune/0},
      {"refresh tokens", &RefreshStore.prune/0},
      {"client assertions", &Token.prune_client_assertions/0},
      {"mail idempotency keys", &IdempotencyKeys.prune/0}
    ]

  defp schedule(opts) do
    _timer = Process.send_after(self(), :pass, Keyword.fetch!(opts, :interval))
    opts
  end

  defp config, do: Keyword.merge(@defaults, Application.get_env(:ehos, __MODULE__, []))
end
