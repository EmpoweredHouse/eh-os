defmodule Ehos.Alerts.Servers do
  @moduledoc """
  The rows of the governance plane's servers, and which of them ended outside an upgrade (D-263).

  An upgrade makes a new pod and asks the old one to stop, so it leaves neither an earlier row with
  the name of a running server's pod, nor one with no stop that is no longer written.
  """

  import Ecto.Query

  require Logger

  alias Ehos.Alerts.Server
  alias Ehos.Repo

  # Another pod's server is gone when it was not alive for this long.
  @gone 3 * 60
  # A server writes each minute; past this, it missed a write.
  @gap 90
  @kept 7 * 24 * 3600

  @doc "Writes that `server`, which started at `started_at`, is alive at `now`."
  @spec alive(Ehos.Alerts.server(), DateTime.t()) :: :ok
  def alive(server, now) do
    unbroken = DateTime.add(now, -@gap)

    row = Map.merge(server, %{alive_at: now, alive_since: now})

    # In one statement, so a gap is measured against the row as it is. A server that was taken for
    # gone while its database was away is not, and its end is told when it comes.
    on_conflict =
      from s in Server,
        update: [
          set: [
            alive_at: ^now,
            back_at: nil,
            told_at: nil,
            alive_since:
              fragment(
                "CASE WHEN ? < ? THEN ? ELSE ? END",
                s.alive_at,
                ^unbroken,
                ^now,
                s.alive_since
              )
          ]
        ]

    {1, _rows} =
      Repo.insert_all(Server, [row], on_conflict: on_conflict, conflict_target: :id)

    :ok
  end

  @doc "As `Ehos.Alerts.stopping/1` says."
  @spec stopping(Ehos.Alerts.server()) :: :ok
  def stopping(server) do
    now = Ehos.Clock.current().utc_now()
    row = Map.merge(server, %{alive_at: now, alive_since: now, stopped_at: now})

    _written =
      Repo.insert_all(Server, [row],
        on_conflict: [set: [stopped_at: now]],
        conflict_target: :id,
        timeout: 2_000
      )

    :ok
  rescue
    exception ->
      Logger.warning("EHOS did not write that it stops: #{inspect(exception.__struct__)}")
      :ok
  end

  @doc "The row of the server `id`, or `nil` before its first write."
  @spec get(Ecto.UUID.t()) :: Server.t() | nil
  def get(id), do: Repo.get(Server, id)

  @doc """
  The earlier servers that ended outside an upgrade and no server found before, found now by `own`,
  which is alive at `now`. Each is given to one caller only.

  An earlier server of `own`'s pod ended so whether it was asked to stop or not: the container was
  started again in the same pod. One of another pod did when it has no stop and was not alive for
  3 minutes; `own` looks for these only while it writes its own row, and has for 3 minutes, since
  after a database that did not answer every row looks old.
  """
  @spec ended(Server.t(), DateTime.t(), told?: boolean()) :: [Server.t()]
  def ended(%Server{} = own, now, told?: told?) do
    gone = DateTime.add(now, -@gone)

    earlier = dynamic([s], s.pod == ^own.pod and s.started_at < ^own.started_at)

    ended =
      if writes?(own, now, gone),
        do:
          dynamic(
            [s],
            ^earlier or (s.pod != ^own.pod and is_nil(s.stopped_at) and s.alive_at < ^gone)
          ),
        else: earlier

    # One statement, not a changeset for each: its `where` gives a row to one of two servers.
    {_count, servers} =
      Repo.update_all(
        from(s in Server, where: is_nil(s.back_at), where: ^ended, select: s),
        set: [back_at: own.started_at, told_at: if(told?, do: now)]
      )

    Enum.sort_by(servers, &ended_at/1, DateTime)
  end

  defp writes?(own, now, gone) do
    not DateTime.before?(own.alive_at, DateTime.add(now, -@gap)) and
      not DateTime.after?(own.alive_since, gone)
  end

  @doc "The servers that ended outside an upgrade and that no mail told of, the earliest first."
  @spec untold() :: [Server.t()]
  def untold do
    from(s in Server, where: not is_nil(s.back_at) and is_nil(s.told_at))
    |> Repo.all()
    |> Enum.sort_by(&ended_at/1, DateTime)
  end

  @doc """
  Marks the ends of `servers` as told at `now`. One that wrote again and ended anew while the mail
  was sent has another end, which stays to be told.
  """
  @spec told([Server.t()], DateTime.t()) :: :ok
  def told(servers, now) do
    for %Server{id: id, back_at: back_at, alive_at: alive_at} <- servers do
      Repo.update_all(
        from(s in Server,
          where: s.id == ^id and s.back_at == ^back_at and s.alive_at == ^alive_at
        ),
        set: [told_at: now]
      )
    end

    :ok
  end

  @doc "When `server` ended, to about a minute: when it was asked to stop, or was last alive."
  @spec ended_at(Server.t()) :: DateTime.t()
  def ended_at(%Server{stopped_at: nil, alive_at: alive_at}), do: alive_at
  def ended_at(%Server{stopped_at: stopped_at}), do: stopped_at

  @doc """
  Forgets the servers that were last alive a week before `now`, but for one whose end is still to be
  found, or was found within the week and is still to be told, as after an installation was off for
  longer.
  """
  @spec forget(DateTime.t()) :: :ok
  def forget(now) do
    week_ago = DateTime.add(now, -@kept)

    _deleted =
      Repo.delete_all(
        from s in Server,
          where: s.alive_at < ^week_ago,
          where:
            not is_nil(s.told_at) or s.back_at < ^week_ago or
              (not is_nil(s.stopped_at) and is_nil(s.back_at))
      )

    :ok
  end
end
