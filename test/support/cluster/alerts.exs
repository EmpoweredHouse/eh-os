# Run by the cluster tests in the governance pod, with `bin/ehos eval`, after a prelude that binds
# `since`, an ISO 8601 time, and administrator.exs and environment.exs, which every script gets.
# The release is not started there, so this opens the repository itself, as Ehos.Release does.
#
# D-263: it prints one line, `ALERTS <json>`: the servers of the governance plane that ran since
# `since`, each its pod, whether it was asked to stop and whether it was found to have ended outside
# an upgrade; and, read from the log store as the server itself reads it, how many connections the
# ingress controller refused since then and the address it refused most.

import Ecto.Query, only: [from: 2]

alias Ehos.Alerts.Server
alias Ehos.Repo
alias Ehos.Telemetry

{:ok, _started} = Application.ensure_all_started(:req)
:ok = Application.ensure_loaded(:ehos)
{:ok, since, _offset} = DateTime.from_iso8601(since)
now = DateTime.utc_now()

{:ok, servers, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    database_awaited.()

    Repo.all(
      from s in Server,
        where: s.alive_at >= ^since or s.stopped_at >= ^since,
        order_by: s.started_at,
        select: %{
          pod: s.pod,
          stopped: not is_nil(s.stopped_at),
          ended: not is_nil(s.back_at)
        }
    )
  end)

refused =
  case Telemetry.connections_refused(since, now) do
    {:ok, by_minute} -> by_minute |> Map.values() |> Enum.sum()
    {:error, reason} -> reason
  end

most =
  case Telemetry.most_refused(since, now) do
    {:ok, {address, count}} -> %{address: address, count: count}
    {:ok, nil} -> nil
    {:error, reason} -> reason
  end

IO.puts("ALERTS " <> Jason.encode!(%{servers: servers, refused: refused, most: most}))
