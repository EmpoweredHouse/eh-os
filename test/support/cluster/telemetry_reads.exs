# Run by the cluster tests in the governance pod, with `bin/ehos eval`, after a prelude that binds
# `email`, and administrator.exs and environment.exs, which every script gets. The release is not
# started there, so this opens the repository itself, as Ehos.Release does.
#
# #495: every reading of logs by the person `email` is recorded as `telemetry.read`, accepted or
# refused, with its scope and filters and never a line. It prints one line,
# `TELEMETRY_READS <json>`: that person's `telemetry.read` events, oldest first, each its outcome,
# capability, reason, application's name, whether it had an environment, its details, and how it
# came (`via`).

import Ecto.Query, only: [from: 2]

alias Ehos.Accounts.Person
alias Ehos.Audit.Event
alias Ehos.Repo

:ok = Application.ensure_loaded(:ehos)

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    database_awaited.()

    Repo.all(
      from e in Event,
        join: p in Person,
        on: p.id == e.actor_id,
        left_join: a in assoc(e, :application),
        where: p.email == ^email and e.action == "telemetry.read",
        order_by: [asc: e.occurred_at, asc: e.id],
        select: %{
          outcome: e.outcome,
          capability: e.capability,
          reason: e.reason,
          application: a.name,
          environment?: not is_nil(e.environment_id),
          details: e.details,
          via: e.via
        }
    )
    |> Jason.encode!()
  end)

IO.puts("TELEMETRY_READS " <> printed)
