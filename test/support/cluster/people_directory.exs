# Run by test/cluster/people_directory_test.exs in the governance pod, with `bin/ehos eval`, after a
# prelude that binds `action` and what it needs, administrator.exs and environment.exs. What the
# prelude binds is read from `binding()`, since this file is compiled whole and each action binds
# only its own. The release is not started there: it opens the repository itself, as Ehos.Release
# does, and starts Ehos.PubSub, which a decision broadcasts its moves on. It prints one line,
# `PEOPLE_DIRECTORY <json>`.
#
# Everything goes through the functions the console calls, as the platform's administrator, so each
# step is decided and recorded as it is there (D-81):
#
# - `"deploy"`, with `environment`, `image`, `manifest` (an `ehos.manifest/v3` asking for the
#   people) and `run` (a number unique to the test run): deploys the image there, in an environment
#   served by `shared` (environment.exs), and invites a person bound only `ledger.clerk` there.
#   Prints the deployment, the application's and the environment's ids, and the path of a one-time
#   sign-in link for the person, which is a credential: the test never prints it.
# - `"agree"` and `"withdraw"`, with `application_id` and `environment_id`: a people manager's
#   agreement that the application's workload may read the people there, and its withdrawal,
#   which prints the refusal when there is none to withdraw.
# - `"refusals"`, with `workload_id`: how many calls of the workload the audit record refused, by
#   action.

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

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    admin = Scope.for_person(administrator.())

    result =
      case given.action do
        "deploy" ->
          environment = served_by_shared.(admin, given.environment)

          deployment =
            case Deployments.deploy(admin, environment, given.image, given.manifest) do
              {:ok, deployment} -> deployment
              {:error, reason} -> raise "the deployment was refused: #{inspect(reason)}"
            end

          # D-82: someone who uses an application and runs nothing of the platform.
          email = "clerk-#{given.run}@people-directory.test"
          person = invite.(email)
          where = {:application, deployment.application_id, environment.id}
          {:ok, _binding} = RoleBindings.bind(admin, person.id, "ledger.clerk", where)
          {:ok, _person, token} = Ehos.Accounts.invite_person(email)

          %{
            deployment: Map.take(deployment, [:id, :state, :object]),
            application_id: deployment.application_id,
            environment_id: environment.id,
            sign_in: "/people/log-in/" <> token
          }

        "agree" ->
          case Agreements.agree(admin, given.application_id, given.environment_id) do
            {:ok, agreement} -> %{agreed: agreement.id}
            {:error, reason} -> raise "the agreement was refused: #{inspect(reason)}"
          end

        "withdraw" ->
          # Refused when there is no agreement to withdraw, as at the start of a run.
          case Agreements.withdraw(admin, given.application_id, given.environment_id) do
            {:ok, agreement} -> %{withdrawn: agreement.id}
            {:error, reason} -> %{refused: inspect(reason)}
          end

        "refusals" ->
          Repo.all(
            from e in Event,
              where: e.actor_id == ^given.workload_id and e.outcome == :refused,
              group_by: e.action,
              select: {e.action, count(e.id)}
          )
          |> Map.new()
      end

    Jason.encode!(result)
  end)

IO.puts("PEOPLE_DIRECTORY " <> printed)
