defmodule Ehos.Alerts.Watch do
  @moduledoc """
  Looks each minute for a server of the governance plane that ended outside an upgrade, and for
  callers refused in number, and tells of them (D-263), and of many roles changed through an
  application (D-267).

  Each is a line at `warning` in EHOS's log, with or without mail, and a mail to each administrator
  of the whole platform who has signed in and is not disabled. At most one mail of a
  kind is sent in an hour, by one server; the next one has everything since the last, an hour back
  at most, and two for role changes. Until the relay accepts a message, the watch tries again each
  minute.

  Refusals are this node's own (`Ehos.Alerts.Refusals`), which no server adds to another's, and the
  connections the ingress controller refused, where the installation keeps the security logs. Both
  are read again each minute for the last hour, so lines that reach the store late are still seen.
  While an upgrade rolls out past this release, the newer one tells.

  It takes the id of the `server` it runs in, how long after its start it looks `first` (10
  seconds), its `interval` (a minute), how long a `message` may take (a minute), the `refusals` it reads and its `name` as start options.
  """

  use GenServer

  require Logger

  alias Ehos.Accounts
  alias Ehos.Accounts.PersonNotifier
  alias Ehos.Alerts.{Notice, Refusals, RoleChangesNotice, Servers}
  alias Ehos.Audit
  alias Ehos.Clock
  alias Ehos.Grants
  alias Ehos.Mailer
  alias Ehos.Telemetry

  # The first look comes soon, so a server that lives under a minute tells too.
  # A relay that takes the connection and says nothing holds a message for a minute. 8 at once end
  # before another server takes the claim over, after 10 minutes, for up to 72 administrators.
  @defaults [
    first: :timer.seconds(10),
    interval: :timer.minutes(1),
    message: :timer.minutes(1),
    refusals: Refusals
  ]
  # An hour in minutes, and the few by which the mail after an hour can be late.
  @back 65
  # Two hours in minutes, and as few.
  @back_changes 125
  @at_once 8

  @doc "Starts the watch for the server `opts[:server]`."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc "One look, as the watch makes it each minute, for the server of the id `server`; `opts` are its start options."
  @spec pass(Ecto.UUID.t(), keyword()) :: :ok
  def pass(server, opts \\ []) do
    opts = Keyword.merge(@defaults, opts)

    if not Audit.upgrade_in_progress?() do
      now = Clock.current().utc_now()
      :ok = restarts(Servers.get(server), now, opts[:message])
      :ok = refusals(opts[:refusals], now, opts[:message])
      :ok = role_changes(now, opts[:message])
    end

    :ok
  end

  ## Restarts

  # Its own row is not written yet.
  defp restarts(nil, _now, _timeout), do: :ok

  defp restarts(own, now, timeout) do
    mails? = Mailer.enabled?()

    for server <- Servers.ended(own, now, told?: not mails?) do
      Logger.warning(
        "The governance plane stopped outside an upgrade at about #{time(Servers.ended_at(server))}, " <>
          "in the pod #{server.pod}. The server that found it started at #{time(server.back_at)}"
      )
    end

    if mails? and Servers.untold() != [], do: mail_restarts(now, timeout)
    Servers.forget(now)
  end

  defp mail_restarts(now, timeout) do
    mail(:restart, now, fn people ->
      # Read again once it is this server's to tell.
      servers = Servers.untold()

      ends =
        for server <- servers,
            do: %{pod: server.pod, ended_at: Servers.ended_at(server), back_at: server.back_at}

      mail_ends(ends, people, timeout, fn -> Servers.told(servers, now) end)
    end)
  end

  # Another server told of them meanwhile.
  defp mail_ends([], _people, _timeout, _told), do: :refused

  defp mail_ends(ends, people, timeout, told) do
    answer = delivered(people, timeout, &PersonNotifier.deliver_restarted(&1, ends))
    if answer == :accepted, do: told.()
    answer
  end

  ## Refusals

  defp refusals(table, now, timeout) do
    to = Refusals.minute(now)
    from = to - @back

    there = stored(from, to)
    here = Refusals.by_minute(from, to, table)
    by_minute = Map.merge(here, there, fn _minute, here, there -> here + there end)

    notice = Notice.get(:refusals)

    logged = since(notice.logged_at, from)

    if Refusals.many?(by_minute, logged) and Notice.log?(notice, now) do
      Logger.warning(
        "EHOS refused at least #{total(by_minute, logged)} connections and requests since #{time(logged)}"
      )
    end

    mailed = since(notice.mailed_at, from)

    if Mailer.enabled?() and Refusals.many?(by_minute, mailed) do
      mail(:refusals, now, fn people ->
        refused = %{
          count: total(by_minute, mailed),
          since: start(mailed),
          most: most(table, there, mailed, to)
        }

        delivered(people, timeout, &PersonNotifier.deliver_refusals(&1, refused))
      end)
    else
      :ok
    end
  end

  ## Role changes

  # Read from the audit record, so what any server decided counts, and for each application since it
  # was last told of itself. Two hours back, since a mail holds the next back for an hour, and 30
  # changes in an hour are then still there to count.
  defp role_changes(now, timeout) do
    from = DateTime.add(now, -@back_changes, :minute)
    :ok = RoleChangesNotice.forget(from)

    case Grants.many_changes(from, now) do
      [] ->
        :ok

      many ->
        notices = RoleChangesNotice.all()

        for {changed, seen} <- untold(many, notices, :logged_at, from, now),
            RoleChangesNotice.log?(place(changed), seen, now),
            do: log_role_changes(changed)

        changed =
          for {changed, _seen} <- untold(many, notices, :mailed_at, from, now), do: changed

        if Mailer.enabled?(), do: mail_role_changes(changed, now, timeout), else: :ok
    end
  end

  # Of `many`, counted since `from`, those with as many since they were last told, counted from
  # then, and with when that was.
  defp untold(many, notices, told, from, now) do
    Enum.flat_map(many, fn changed ->
      seen = notices |> Map.get(place(changed), %RoleChangesNotice{}) |> Map.fetch!(told)

      if seen && DateTime.after?(seen, from),
        do: later(place(changed), seen, now),
        else: [{Map.put(changed, :since, from), seen}]
    end)
  end

  defp later(place, seen, now) do
    for changed <- Grants.many_changes(seen, now, place),
        do: {Map.put(changed, :since, seen), seen}
  end

  defp place(changed), do: {changed.application_id, changed.environment_id}

  defp log_role_changes(changed) do
    Logger.warning(
      "People changed #{changed.changes} roles through the application #{changed.application} " <>
        "in the environment #{changed.environment} since #{time(changed.since)}" <>
        if(changed.stopped?, do: ", and one reached the limit of 24 hours", else: "")
    )
  end

  defp mail_role_changes([], _now, _timeout), do: :ok

  defp mail_role_changes(changed, now, timeout) do
    mail(:role_changes, now, fn people ->
      answer = delivered(people, timeout, &PersonNotifier.deliver_role_changes(&1, changed))
      if answer == :accepted, do: RoleChangesNotice.mailed(Enum.map(changed, &place/1), now)
      answer
    end)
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
  # so the number is the least it can be. `there` is what the ingress controller refused by minute;
  # when the store counted that and cannot say whom, or this node did not count each address, no
  # address is named, since an administrator may block the one who is.
  defp most(table, there, from, to) do
    case {Refusals.most(from, to, table), most_there(from, to)} do
      {:uncounted, {:ok, {:all, _count} = most}} ->
        most

      {:uncounted, _there} ->
        nil

      {here, {:ok, most}} ->
        Enum.max_by(Enum.reject([here, most], &is_nil/1), &elem(&1, 1), fn -> nil end)

      {here, {:error, :unavailable}} when there == %{} ->
        here

      {_here, {:error, :unavailable}} ->
        nil
    end
  end

  defp most_there(from, to) do
    with {:error, :unavailable} <- Telemetry.most_refused(start(from), start(to)),
         do: Telemetry.most_refused(start(to - 5), start(to))
  end

  defp start(minute), do: DateTime.from_unix!(minute * 60)

  ## The mail

  # `send` mails the people it is given and says whether the relay accepted a message. When it may
  # have, and did not say so in time, the claim is left to run out after 10 minutes: a relay that
  # is slow to answer does not get the same mail each minute.
  defp mail(kind, now, send) do
    _notice = Notice.get(kind)

    if Notice.claim?(kind, now) do
      case send.(Accounts.platform_administrators()) do
        :accepted -> Notice.mailed(kind, now)
        :refused -> Notice.not_mailed(kind, now)
        :unknown -> :ok
      end
    else
      :ok
    end
  end

  # Each on its own and in a bounded time, so one that fails leaves the others to be sent;
  # PersonNotifier logs a refusal of the relay's.
  defp delivered(people, timeout, deliver) do
    answers =
      people
      |> Task.async_stream(&taken?(&1, deliver),
        max_concurrency: @at_once,
        timeout: timeout,
        on_timeout: :kill_task
      )
      |> Enum.to_list()

    cond do
      {:ok, true} in answers ->
        :accepted

      {:exit, :timeout} in answers ->
        Logger.warning(
          "The mail relay did not answer in time, so EHOS may not have mailed an alert"
        )

        :unknown

      true ->
        :refused
    end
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
      :ok = pass(Keyword.fetch!(opts, :server), opts)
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
