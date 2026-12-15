defmodule Ehos.SignIn.Pruner do
  @moduledoc """
  Forgets what sign-in no longer needs, on a schedule: ended sessions
  (`Ehos.SignIn.prune_ended_sessions/0`), expired authorization codes
  (`Ehos.SignIn.CodeStore.prune/0`), expired refresh tokens (`Ehos.SignIn.RefreshStore.prune/0`)
  and used client assertions that expired (`Ehos.SignIn.Token.prune_client_assertions/0`), and
  the keys of mail calls past their day (`Ehos.Mail.IdempotencyKeys.prune/0`), and the attempts to
  link a GitHub account past their time (`Ehos.DeploymentIdentities.GitHubAccounts.prune_link_attempts/0`), and ends the
  sign-ins of a built-in client the installation turned off (`Ehos.SignIn.end_turned_off_clients/1`), a minute
  or less after the node starts and then `interval` milliseconds after each pass. Each table then
  holds what it must keep and about one interval more, whether or not anyone signs in.
  The first pass comes soon, at a random moment, so nodes that restart more often than the
  interval still prune, and not all at once.

  It runs apart from the requests that write those rows, and outside any transaction: a sign-out,
  an authorization, a code exchange or a renewal never fails because of it, after it has issued
  something, nor waits on another request's delete. One runs on each governance node; their
  deletes skip the rows another holds, so two passes never wait on each other there, and delete in
  batches (`Ehos.Repo.Prune`), so a long backlog still shrinks. Ending a turned-off client's
  sign-ins is the exception: it revokes each family under that family's lock, so a second pass
  that reaches the same family waits for the first. A store whose prune raises is
  logged, the stores after it are still pruned, and the next pass prunes it again.

  It takes `interval` (15 minutes) and `first_within` (a minute) as start options; whether a
  governance node starts it is `Ehos.Application`'s setting. Nothing else prunes these tables, the used client
  assertions included, which no token request deletes any more: while no node's pruner runs, all
  six grow.
  """

  use GenServer

  require Logger

  alias Ehos.DeploymentIdentities.GitHubAccounts
  alias Ehos.Mail.IdempotencyKeys
  alias Ehos.SignIn
  alias Ehos.SignIn.{CodeStore, RefreshStore, Token}

  @defaults [interval: :timer.minutes(15), first_within: :timer.minutes(1)]

  @doc """
  Starts the pruner. `opts` may give another `interval` and `first_within`, the bound on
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
    # The node's start, not this process's: a pruner its supervisor restarts keeps it.
    up_us =
      System.convert_time_unit(
        System.monotonic_time() - :erlang.system_info(:start_time),
        :native,
        :microsecond
      )

    started_at = DateTime.add(Ehos.Clock.current().utc_now(), -up_us, :microsecond)

    opts =
      @defaults
      |> Keyword.merge(opts)
      |> Keyword.put_new_lazy(:prunes, fn -> prunes(started_at) end)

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

  defp prunes(started_at),
    do: [
      {"ended sign-in sessions", &SignIn.prune_ended_sessions/0},
      {"sign-in codes", &CodeStore.prune/0},
      {"refresh tokens", &RefreshStore.prune/0},
      {"client assertions", &Token.prune_client_assertions/0},
      {"mail idempotency keys", &IdempotencyKeys.prune/0},
      {"GitHub link attempts", &GitHubAccounts.prune_link_attempts/0},
      {"sign-ins of clients turned off", fn -> SignIn.end_turned_off_clients(started_at) end}
    ]

  defp schedule(opts) do
    _timer = Process.send_after(self(), :pass, Keyword.fetch!(opts, :interval))
    opts
  end
end
