defmodule Ehos.Licensing.Warnings do
  @moduledoc """
  The warnings loop (D-247): each minute, on each governance node, it writes the ends of the
  Enterprise licenses that ended by time, and mails each enabled person who holds
  `ehos.license.manage` at the platform 30, 7 and 1 days before an end and on the day of the lapse.
  It needs no license server, so an installation with no internet access is warned too.

  One tick, under a database lock of its own, writes the ends, adds a message for each recipient
  at the latest threshold due, and claims the messages not yet sent; it sends them after the
  commit. A threshold missed while no node ran is sent once, as the latest due. A claim not marked
  sent within 10 minutes, after a failed delivery or a node that stopped, is claimed again; a
  message is tried at most 6 times, and each failure is logged. An installation that sends no mail
  adds no message.
  """

  use GenServer

  require Logger

  alias Ehos.Accounts
  alias Ehos.Accounts.PersonNotifier
  alias Ehos.Clock
  alias Ehos.Licensing.{Feature, Node, Queue, Release, Store}
  alias Ehos.Mailer
  alias Ehos.Repo

  @manage "ehos.license.manage"
  @reclaim 600
  @tries 6
  @defaults [interval: :timer.minutes(1)]

  @doc "Starts the loop. `opts` may give another `interval`, in milliseconds, and `name`."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc """
  One tick, as the loop makes it each interval, at the clock's time: writes the ends, then claims
  and sends the messages due. A message that fails is logged, and the tick goes on.
  """
  @spec tick() :: :ok
  def tick do
    now = Clock.unix_now()
    {:ok, claimed} = Repo.transact(fn -> {:ok, claimed(now)} end)
    Enum.each(claimed, &send_mail(&1, now))
  end

  defp claimed(now) do
    :ok = Store.lock_warnings()
    :ok = Store.write_ends_by_time(now)
    features = Release.current().features()

    with true <- Mailer.enabled?(),
         %{} = warning <- warning(features, now) do
      threshold = mail_threshold(warning.threshold)
      people = for {person, _scopes} <- Accounts.people_holding(@manage, :platform), do: person
      :ok = Store.add_warning_mails(Enum.map(people, & &1.id), warning, threshold)
      by_id = Map.new(people, &{&1.id, &1})

      claims =
        Store.claim_warning_mails(warning, threshold, now, reclaim: @reclaim, tries: @tries)

      # A person who no longer holds the capability, or was disabled, is not mailed again.
      for claim <- claims,
          person = by_id[claim.person_id],
          do: {claim, person, words(warning, features, now)}
    else
      _none -> []
    end
  end

  # The warning from the stored licenses, each checked again, not only those a node holds.
  defp warning(features, now) do
    sub = Store.identity().kid

    licenses =
      Release.current().keys() |> Node.context(sub, Store.revocations(), now) |> Node.held()

    Queue.warning(licenses, now, Store.ends(now), Enum.map(features, &Feature.name/1))
  end

  # After the day of the lapse, the message of the lapse is still the one due.
  defp mail_threshold(:lapsed), do: :lapse_day
  defp mail_threshold(threshold), do: threshold

  defp words(warning, features, now) do
    labels = Map.new(features, &{Feature.name(&1), &1.label})

    %{
      state: if(warning.ends_at > now, do: :ending, else: :lapsed),
      date: warning.ends_at |> DateTime.from_unix!() |> DateTime.to_date(),
      days_left: max(div(warning.ends_at - now + 86_399, 86_400), 0),
      features: Enum.map(warning.features, &Map.fetch!(labels, &1))
    }
  end

  defp send_mail({claim, person, words}, now) do
    case PersonNotifier.deliver_enterprise_warning(person, words) do
      {:ok, _email} -> :ok = Store.warning_mail_sent(claim.id, now)
      {:error, _reason} -> gave_up(claim)
    end
  rescue
    exception ->
      Logger.error(
        "The Enterprise warning #{claim.id} was not sent: #{inspect(exception.__struct__)}"
      )

      gave_up(claim)
  end

  defp gave_up(%{tries: tries} = claim) when tries >= @tries,
    do: Logger.error("EHOS gave up the Enterprise warning #{claim.id} after #{tries} tries")

  defp gave_up(_claim), do: :ok

  @impl true
  def init(opts), do: {:ok, schedule(Keyword.merge(@defaults, opts))}

  @impl true
  def handle_info(:tick, opts) do
    try do
      :ok = tick()
    rescue
      exception ->
        Logger.warning("The warnings loop failed: #{inspect(exception.__struct__)}")
    end

    {:noreply, schedule(opts)}
  end

  defp schedule(opts) do
    _timer = Process.send_after(self(), :tick, Keyword.fetch!(opts, :interval))
    opts
  end
end
