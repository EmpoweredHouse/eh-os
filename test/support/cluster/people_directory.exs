# Run by test/cluster/people_directory_test.exs in the governance pod, with `bin/ehos eval`, after a
# prelude that binds `action` and what it needs, administrator.exs and environment.exs. What the
# prelude binds is read from `binding()`, since this file is compiled whole and each action binds
# only its own. The release is not started there: it opens the repository itself, as Ehos.Release
# does, and starts Ehos.PubSub, which a decision broadcasts its moves on. It prints one line,
# `PEOPLE_DIRECTORY <json>`.
#
# The deployment, the binding and the agreements go through the functions the console calls, as the
# platform's administrator, so each is decided and recorded as it is there (D-81):
#
# - `"deploy"`, with `environment`, `image` and `manifest` (an `ehos.manifest/v3` asking for the
#   people): deploys the image there, in an environment served by `shared` (environment.exs).
#   Prints the deployment and the application's and the environment's ids.
# - `"clerk"`, with `application_id`, `environment_id` and `run` (a number unique to the test run):
#   invites a person as the console does when it sends no mail, handing the link back, binds them
#   only `ledger.clerk` there, and invites them again, since binding a role ends the links of
#   someone who has not joined (D-47). Prints the path of the second one-time sign-in link, which
#   lives 15 minutes and is a credential: the test never prints it.
# - `"agree"` and `"withdraw"`, with `application_id` and `environment_id`: a people manager's
#   agreement that the application's workload may read the people there, and its withdrawal,
#   which prints the refusal when there is none to withdraw.
# - `"refusals"`, with `workload_id`: how many calls of the workload the audit record refused, by
#   action.
# - `"refused_call_age"`, with `workload_id`: how many milliseconds ago the workload's latest refused
#   call (`api.call`) was recorded, or `nil` for none, measured on the database's clock alone, which
#   set the row's time.

alias Ehos.Accounts.Scope
alias Ehos.Audit.Event
alias Ehos.Deployments
alias Ehos.People.Agreements
alias Ehos.Repo
alias Ehos.RoleBindings

import Ecto.Query

given = Map.new(binding())

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

deployed = fn admin, environment ->
  case promoted.(admin, environment, given.image, given.manifest) do
    {:ok, deployment} -> deployment
    {:error, reason} -> raise "the deployment was refused: #{inspect(reason)}"
  end
end

agreed = fn admin ->
  case Agreements.agree(admin, given.application_id, given.environment_id) do
    {:ok, agreement} -> %{agreed: agreement.id}
    {:error, reason} -> raise "the agreement was refused: #{inspect(reason)}"
  end
end

# Refused when there is no agreement to withdraw, as at the start of a run.
withdrawn = fn admin ->
  case Agreements.withdraw(admin, given.application_id, given.environment_id) do
    {:ok, agreement} -> %{withdrawn: agreement.id}
    {:error, reason} -> %{refused: inspect(reason)}
  end
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    database_awaited.()
    admin = Scope.for_person(administrator.())

    result =
      case given.action do
        "deploy" ->
          environment = served_by_shared.(admin, given.environment)

          deployment = deployed.(admin, environment)

          %{
            deployment: Map.take(deployment, [:id, :state, :object]),
            application_id: deployment.application_id,
            environment_id: environment.id
          }

        "clerk" ->
          # D-82: someone who uses an application and runs nothing of the platform.
          email = "clerk-#{given.run}@people-directory.test"

          invited = fn ->
            case Ehos.People.invite_person(admin, email, & &1) do
              {:ok, person, {:link, token}} -> {person, token}
              {:ok, _person, other} -> raise "the invitation was delivered as #{inspect(other)}"
              {:error, reason} -> raise "the invitation was refused: #{inspect(reason)}"
            end
          end

          {person, _ended} = invited.()
          where = {:application, given.application_id, given.environment_id}
          {:ok, _binding} = RoleBindings.bind(admin, person.id, "ledger.clerk", where)
          {_person, token} = invited.()
          %{sign_in: "/people/log-in/" <> token}

        "agree" ->
          agreed.(admin)

        "withdraw" ->
          withdrawn.(admin)

        "refusals" ->
          Repo.all(
            from e in Event,
              where: e.actor_id == ^given.workload_id and e.outcome == :refused,
              group_by: e.action,
              select: {e.action, count(e.id)}
          )
          |> Map.new()

        "refused_call_age" ->
          age =
            Repo.one(
              from e in Event,
                where:
                  e.actor_id == ^given.workload_id and e.outcome == :refused and
                    e.action == "api.call",
                select:
                  fragment(
                    "(extract(epoch from clock_timestamp() - max(?)) * 1000)::bigint",
                    e.occurred_at
                  )
            )

          %{age_ms: age}
      end

    Jason.encode!(result)
  end)

IO.puts("PEOPLE_DIRECTORY " <> printed)
