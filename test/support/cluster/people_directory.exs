# Run by Ehos.ClusterPeople, for test/cluster/people_directory_test.exs and people_client_test.exs,
# in the governance pod, with `bin/ehos eval`, after a prelude that binds `action` and what it
# needs, administrator.exs and environment.exs. What the prelude binds is read from `binding()`,
# since this file is compiled whole and each action binds only its own. The release is not started
# there: it opens the repository itself, as Ehos.Release does, and starts Ehos.PubSub, which a
# decision broadcasts its moves on. It prints one line, `PEOPLE_DIRECTORY <json>`.
#
# The deployment, the binding and the agreements go through the functions the console calls, as the
# platform's administrator, so each is decided and recorded as it is there (D-81):
#
# - `"deploy"`, with `environment`, `image` and `manifest` (one that asks for the people): deploys
#   the image there, in an environment served by `shared` (environment.exs). Prints the
#   deployment and the application's and the environment's ids.
# - `"clerk"`, with `application_id`, `environment_id` and `run` (a number unique to the test run):
#   invites a person as the console does when it sends no mail, handing the link back, binds them
#   only `ledger.clerk` there, and invites them again, since binding a role ends the links of
#   someone who has not joined (D-47). Prints the path of the second one-time sign-in link, which
#   lives 15 minutes and is a credential: the test never prints it.
# - `"own_people"`, with `application_id`, `environment_id` and `run`: three people, each invited,
#   joined through the sign-in link the invitation hands back, and named: a clerk and an auditor,
#   bound `ledger.clerk` and `ledger.auditor` there, and a stranger bound nothing there. Their
#   emails start with `own-<run>-`. Prints each one's id, and the id of the role binding.
# - `"unbind"`, with `binding_id`: that role binding removed.
# - `"manager"`, with `run`: a person joined as those are, with a password of their own, since only
#   a password signs a terminal in (D-89), and bound `ehos.administrator` at the whole platform,
#   which manages people. Prints their email, their password and the id of that role binding: the
#   password is a credential, and the test never prints it.
# - `"agree"` and `"withdraw"`, with `application_id` and `environment_id`: a people manager's
#   agreement that the application's workload may read the people there, as far as `parts` says
#   when it is given (D-259), and its withdrawal, which prints the refusal when there is none to
#   withdraw.
# - `"refusals"`, with `workload_id`: how many calls of the workload the audit record refused, by
#   action.
# - `"refused_call_age"`, with `workload_id`: how many milliseconds ago the workload's latest refused
#   call (`api.call`) was recorded, or `nil` for none, measured on the database's clock alone, which
#   set the row's time.

alias Ehos.Accounts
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
  parts = Map.get(given, :parts, %{})

  case Agreements.agree(admin, given.application_id, given.environment_id, parts) do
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

# Invited as the console invites when it sends no mail, and joined by following the link that hands
# back, as its page signs them in. Named as the people page names a person.
joined = fn admin, email, name ->
  token =
    case Ehos.People.invite_person(admin, email, & &1) do
      {:ok, _person, {:link, token}} -> token
      {:ok, _person, other} -> raise "the invitation was delivered as #{inspect(other)}"
      {:error, reason} -> raise "the invitation was refused: #{inspect(reason)}"
    end

  with {:ok, {person, _ended}} <- Accounts.login_person_by_magic_link(token),
       {:ok, named} <- Accounts.rename_person(admin, person, name) do
    named
  else
    {:error, _refused} -> raise "a person of the run did not join"
  end
end

bound = fn admin, person, role, where ->
  case RoleBindings.bind(admin, person.id, role, where) do
    {:ok, binding} -> binding
    {:error, reason} -> raise "#{role} was not bound: #{inspect(reason)}"
  end
end

unbound = fn admin ->
  case RoleBindings.unbind(admin, given.binding_id) do
    {:ok, binding} -> %{unbound: binding.id}
    {:error, reason} -> raise "the role was not taken away: #{inspect(reason)}"
  end
end

manager = fn admin ->
  person = joined.(admin, "manager-#{given.run}@people-directory.test", "The manager")
  binding = bound.(admin, person, "ehos.administrator", :platform)

  # 43 characters, which `Ehos.ClusterCase.redacted/1` cuts wherever they are printed, and nothing a
  # form encoding mangles.
  password = 32 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
  attrs = %{"password" => password, "password_confirmation" => password}

  case Accounts.update_person_password(Scope.for_person(person), attrs) do
    {:ok, _changed} -> %{email: person.email, password: password, binding_id: binding.id}
    {:error, _refused} -> raise "the manager's password was not set"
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

        "own_people" ->
          where = {:application, given.application_id, given.environment_id}

          for {name, role} <- [
                {"clerk", "ledger.clerk"},
                {"auditor", "ledger.auditor"},
                {"stranger", nil}
              ],
              into: %{} do
            email = "own-#{given.run}-#{name}@people-directory.test"
            person = joined.(admin, email, "The #{name}")
            binding = if role, do: bound.(admin, person, role, where)
            {name, %{id: person.id, binding_id: binding && binding.id}}
          end

        "unbind" ->
          unbound.(admin)

        "manager" ->
          manager.(admin)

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
