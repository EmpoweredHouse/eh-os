defmodule Ehos.Alerts.Watch do
  @moduledoc """
  Looks each minute for a server of the governance plane that ended outside an upgrade, and for
  callers refused in number, and tells of them (D-263).

  Each is a line at `warning` in EHOS's log, with or without mail, and a mail to each administrator
  of the whole platform who has signed in. At most one mail of a kind is sent in an hour, by one
  server; the next one has everything since the last. Until the relay accepts a message, the watch
  tries again each minute.

  Refusals are this node's own (`Ehos.Alerts.Refusals`), which no server adds to another's, and the
  connections the ingress controller refused, where the installation keeps the security logs. Both
  are read again each minute for the last hour, so lines that reach the store late are still seen.
  While an upgrade rolls out past this release, the newer one tells.

  It takes the id of the `server` it runs in, how long after its start it looks `first` (10
  seconds), its `interval` (a minute), the `refusals` it reads and its `name` as start options.
  """

  use GenServer

  require Logger

  alias Ehos.Accounts
  alias Ehos.Accounts.PersonNotifier
  alias Ehos.Alerts.{Notice, Refusals, Servers}
  alias Ehos.Audit
  alias Ehos.Clock
  alias Ehos.Mailer
  alias Ehos.Telemetry

  # The first look comes soon, so a server that lives under a minute tells too.
  @defaults [first: :timer.seconds(10), interval: :timer.minutes(1), refusals: Refusals]
  # An hour in minutes, and the few by which the mail after an hour can be late.
  @back 65
  # A relay that takes the connection and says nothing holds a message this long. All of them
  # together end well before another server takes the claim over, after 10 minutes.
  @message :timer.seconds(30)
  @at_once 8

  @doc "Starts the watch for the server `opts[:server]`."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc "One look, as the watch makes it each minute, for the server of the id `server`."
  @spec pass(Ecto.UUID.t(), atom()) :: :ok
  def pass(server, refusals \\ Refusals) do
    if not Audit.upgrade_in_progress?() do
      now = Clock.current().utc_now()
      :ok = restarts(Servers.get(server), now)
      :ok = refusals(refusals, now)
      :ok = Servers.forget(now)
    end

    :ok
  end

  ## Restarts

  # Its own row is not written yet.
  defp restarts(nil, _now), do: :ok

  defp restarts(own, now) do
    mails? = Mailer.enabled?()

    for server <- Servers.ended(own, now, told?: not mails?) do
      Logger.warning(
        "The governance plane stopped outside an upgrade at about #{time(Servers.ended_at(server))}, " <>
          "in the pod #{server.pod}. The server that found it started at #{time(server.back_at)}"
      )
    end

    if mails? and Servers.untold() != [], do: mail_restarts(now), else: :ok
  end

  defp mail_restarts(now) do
    mail(:restart, now, fn people ->
      # Read again once it is this server's to tell.
      servers = Servers.untold()

      ends =
        for server <- servers,
            do: %{pod: server.pod, ended_at: Servers.ended_at(server), back_at: server.back_at}

      sent? = ends != [] and delivered?(people, &PersonNotifier.deliver_restarted(&1, ends))
      if sent?, do: Servers.told(servers, now)
      sent?
    end)
  end

  ## Refusals

  defp refusals(table, now) do
    to = Refusals.minute(now)
    from = to - @back

    by_minute =
      Map.merge(Refusals.by_minute(from, to, table), stored(from, to), fn _minute, here, there ->
        here + there
      end)

    notice = Notice.get(:refusals)

    logged = since(notice.logged_at, from)

    if Refusals.many?(by_minute, logged) and Notice.log?(notice, now) do
      Logger.warning(
        "EHOS refused #{total(by_minute, logged)} connections and requests since #{time(logged)}"
      )
    end

    mailed = since(notice.mailed_at, from)

    if Mailer.enabled?() and Refusals.many?(by_minute, mailed) do
      mail(:refusals, now, fn people ->
        refused = %{
          count: total(by_minute, mailed),
          since: start(mailed),
          most: most(table, mailed, to)
        }

        delivered?(people, &PersonNotifier.deliver_refusals(&1, refused))
      end)
    else
      :ok
    end
  end

  # By minute, what the ingress controller refused. Without the security logs, or while their store
  # does not answer, nothing: the store's reader logs why. In a flood an hour of lines can be more
  # than the store counts in time, and the last 5 minutes are enough to tell.
  defp stored(from, to) do
    with {:error, :unavailable} <- refused_there(from, to),
         {:error, :unavailable} <- refused_there(to - 5, to) do
      %{}
    else
      {:ok, counts} -> Map.new(counts, fn {time, count} -> {Refusals.minute(time), count} end)
    end
  end

  defp refused_there(from, to), do: Telemetry.connections_refused(start(from), start(to))

  # The minute after what was told last, at most an hour back.
  defp since(nil, from), do: from
  defp since(told_at, from), do: max(Refusals.minute(told_at), from)

  defp total(by_minute, from),
    do: Enum.sum(for {minute, count} <- by_minute, minute >= from, do: count)

  # The address with the most refusals, here or at the ingress controller: the two are not added,
  # so the number is the least it can be.
  defp most(table, from, to) do
    there =
      case Telemetry.most_refused(start(from), start(to)) do
        {:ok, most} -> most
        {:error, :unavailable} -> nil
      end

    [Refusals.most(from, to, table), there]
    |> Enum.reject(&is_nil/1)
    |> Enum.max_by(&elem(&1, 1), fn -> nil end)
  end

  defp start(minute), do: DateTime.from_unix!(minute * 60)

  ## The mail

  # `send` mails the people it is given and says whether the relay accepted a message.
  defp mail(kind, now, send) do
    _notice = Notice.get(kind)

    if Notice.claim?(kind, now) do
      if send.(Accounts.platform_administrators()),
        do: Notice.mailed(kind, now),
        else: Notice.not_mailed(kind)
    else
      :ok
    end
  end

  # Each on its own and in a bounded time, so one that fails leaves the others to be sent;
  # PersonNotifier logs a refusal of the relay's.
  defp delivered?(people, deliver) do
    people
    |> Task.async_stream(&taken?(&1, deliver),
      max_concurrency: @at_once,
      timeout: @message,
      on_timeout: :kill_task
    )
    |> Enum.map(&(&1 == {:ok, true}))
    |> Enum.any?()
  end

  defp taken?(person, deliver) do
    match?({:ok, _email}, deliver.(person))
  rescue
    exception ->
      Logger.warning("EHOS did not mail an alert: #{inspect(exception.__struct__)}")
      false
  end

  defp time(minute) when is_integer(minute), do: minute |> start() |> time()
  defp time(%DateTime{} = time), do: Calendar.strftime(time, "%Y-%m-%d %H:%M UTC")

  ## The process

  @impl true
  def init(opts) do
    opts = Keyword.merge(@defaults, opts)
    {:ok, schedule(opts, :first)}
  end

  @impl true
  def handle_info(:pass, opts) do
    try do
      :ok = pass(Keyword.fetch!(opts, :server), Keyword.fetch!(opts, :refusals))
    rescue
      # A database that does not answer, or a message that raised: the next minute looks again.
      exception ->
        Logger.warning(
          "The watch of the governance plane failed: #{inspect(exception.__struct__)}"
        )
    end

    {:noreply, schedule(opts, :interval)}
  end

  defp schedule(opts, wait) do
    _timer = Process.send_after(self(), :pass, Keyword.fetch!(opts, wait))
    opts
  end
end
