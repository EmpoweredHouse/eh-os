# Run by test/cluster/mapped_domain_flow_test.exs in the governance pod, with `bin/ehos eval`, after
# a prelude that binds `action` and what it needs, administrator.exs and environment.exs. What the
# prelude binds is read from `binding()`, since this file is compiled whole and each action binds
# only its own. The release is not started there: it opens the repository itself, as Ehos.Release
# does, and starts Ehos.PubSub, which a decision broadcasts its moves on. It prints one line,
# `MAPPED_DOMAIN <json>`.
#
# A mapping is made and removed through the functions the console calls, as the platform's
# administrator, so each is decided and recorded as it is there (D-155):
#
# - `"map"`, with `domain`, `application` and `environment`: maps the domain to the application's
#   entry `web` there. Prints the mapping, or the refusal.
# - `"step"`, with `domain`: one pass of the governance server's checker, `Ehos.Domains.check_due/0`
#   then `Ehos.Domains.advance/0`, with this VM's resolver, which is the server's. A check the
#   mapping waits for is made due first, so the test does not wait a minute for the first one, or
#   up to thirty seconds for the checker's pass; the switched mapping's hourly check is left to
#   its hour. The server's own checker passes meanwhile, and each check is claimed, so either one
#   makes it. Prints the mapping's row, or `gone` once it is deleted.
# - `"remove"`, with `domain`: removes the mapping. Prints it, or the refusal.
# - `"forget"`, with `domain`: deletes what a run stopped before its end left of the mapping, and
#   takes it out of the spec of its application's deployments, as `Ehos.Domains` does when it
#   deletes one. Prints whether there was one.

import Ecto.Query, only: [from: 2]

alias Ehos.Accounts.Scope
alias Ehos.Deployments
alias Ehos.Domains
alias Ehos.Domains.Mapping
alias Ehos.Repo

given = Map.new(binding())

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

shown = fn
  {:ok, reading} ->
    %{
      mapped: Map.take(reading, [:name, :application, :environment, :entry, :state, :removing])
    }

  {:error, refusal} ->
    %{refused: refusal}
end

row = fn name ->
  case Repo.get_by(Mapping, name: name) do
    nil ->
      %{gone: true}

    mapping ->
      Map.take(mapping, [:state, :switched, :removal, :failure, :check, :next_check_at])
  end
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    database_awaited.()
    admin = Scope.for_person(administrator.())

    result =
      case given.action do
        "map" ->
          shown.(
            Domains.map(admin, %{
              "domain" => given.domain,
              "application" => given.application,
              "environment" => given.environment
            })
          )

        "step" ->
          now = Ehos.Clock.current().utc_now()

          {_hurried, _rows} =
            Repo.update_all(
              from(m in Mapping,
                where:
                  m.name == ^given.domain and
                    (m.state == :waiting_for_dns or
                       (m.state == :switching and not m.switched and is_nil(m.removal)))
              ),
              set: [next_check_at: now]
            )

          checked = Domains.check_due()
          moved = Domains.advance()
          Map.merge(row.(given.domain), %{checked: checked, moved: moved})

        "remove" ->
          shown.(Domains.remove(admin, given.domain))

        "forget" ->
          {:ok, forgot} =
            Repo.transact(fn ->
              # The mapping's row before the served domains' lock, as Ehos.Domains takes them: a
              # DNS check of it running at once serves under both.
              case Repo.one(from m in Mapping, where: m.name == ^given.domain, lock: "FOR UPDATE") do
                nil ->
                  {:ok, false}

                mapping ->
                  :ok =
                    Deployments.lock_served_domains(
                      mapping.application_id,
                      mapping.environment_id
                    )

                  _deleted = Repo.delete!(mapping)

                  # What Ehos.Domains.serve/2 writes, every other mapping there from Issuing on
                  # (served?/1), copied: it is private, and a cleanup has no place in it. A
                  # change to either is a change here.
                  domains =
                    Repo.all(
                      from m in Mapping,
                        where:
                          m.application_id == ^mapping.application_id and
                            m.environment_id == ^mapping.environment_id and
                            m.state in [:issuing, :switching, :active, :lost],
                        order_by: m.entry
                    )
                    |> Enum.map(
                      &%{
                        "entry" => &1.entry,
                        "name" => &1.name,
                        "switched" => &1.switched,
                        "removing" => not is_nil(&1.removal),
                        "lost" => &1.state == :lost
                      }
                    )

                  :ok =
                    Deployments.serve_domains(
                      mapping.application_id,
                      mapping.environment_id,
                      domains
                    )

                  {:ok, true}
              end
            end)

          %{forgot: forgot}
      end

    Jason.encode!(result)
  end)

IO.puts("MAPPED_DOMAIN " <> printed)
