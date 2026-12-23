# Run by test/cluster/browser_sign_in_test.exs and browser_sign_in_expiry_test.exs in the governance pod, with `bin/ehos eval`, after a
# prelude that binds `action` and what it needs, administrator.exs and environment.exs. What the
# prelude binds is read from `binding()`, since this file is compiled whole and each action binds
# only its own. The release is not started there: it opens the repository itself, as Ehos.Release
# does, and starts Ehos.PubSub, which a decision broadcasts its moves on. It prints one line,
# `BROWSER_SIGN_IN <json>`.
#
# Everything goes through the functions the console calls, as the platform's administrator, so each
# is decided and recorded as it is there:
#
# - `"deploy"`, with `environment`, `images` and `manifests` (each by application, ledger's
#   manifest a v5): deploys each application's image with its manifest there, in an environment
#   served by `shared` (environment.exs). Each candidate is deployed in `<application>-signin`,
#   removed once it is promoted: ledger's image here is newer than the one the other tests deploy
#   in `ledger-candidate`, and its migrations would move that database past it (#803). Prints each
#   deployment, the applications' ids and the environment's.
# - `"person"`, with `email`, `roles` (role names), `environment_id` and `application_ids` (by
#   application): invites a person as the console does when it sends no mail, binds them each
#   role in its application there (none for empty `roles`), and invites them again, since binding
#   a role ends the links of someone who has not joined (D-47). Prints the person's id, the
#   bindings' ids and the path of the second one-time sign-in link, which lives 15 minutes and is a
#   credential: the test never prints it.
# - `"unbind"`, with `binding_ids`: removes those bindings, as the console does.
# - `"agree"` and `"withdraw"`, with `client`, `application_id` and `environment_id`: the
#   agreement on the application's side that the pages of `client`'s workload may get credentials
#   for it there (D-70), and its withdrawal, which prints the refusal when there is none.
# - `"refusals"`, with `email`: the reasons of the sign-ins at EHOS refused to that person, in the
#   audit record (FM-16, FM-21).
# - `"grants"`, with `email`: the grants and revocations that person made through an application
#   (D-112), in the audit record, oldest first: each one's action, outcome, reason, and the role
#   and the rule its details name.

alias Ehos.Accounts
alias Ehos.Accounts.Scope
alias Ehos.Applications.Application, as: App
alias Ehos.Audit.Event
alias Ehos.Deployments
alias Ehos.Environments
alias Ehos.Environments.Environment
alias Ehos.Repo
alias Ehos.RoleBindings
alias Ehos.SignIn.Agreements

import Ecto.Query

given = Map.new(binding())

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

# Taken down whole, its candidate withdrawn and its data dropped (D-100): production runs on, and
# the installation keeps room for six (D-98).
signin_removed = fn admin, name ->
  candidates = Environments.get_environment_by_name("#{name}-signin")

  case Ehos.EnvironmentLifecycle.remove(admin, candidates, candidates.name) do
    {:ok, _removed} -> :ok
    {:error, reason} -> raise "#{name}-signin was not removed: #{inspect(reason)}"
  end
end

bound = fn admin, person_id, role, where ->
  case RoleBindings.bind(admin, person_id, role, where) do
    {:ok, binding} -> binding.id
    {:error, reason} -> raise "#{role} was not bound: #{inspect(reason)}"
  end
end

unbound = fn admin, id ->
  case RoleBindings.unbind(admin, id) do
    {:ok, _binding} -> id
    {:error, reason} -> raise "#{id} was not unbound: #{inspect(reason)}"
  end
end

agreed = fn admin, client, application, environment ->
  case Agreements.agree(admin, client, application, environment) do
    {:ok, agreement} -> %{agreed: agreement.id}
    {:error, reason} -> raise "the agreement was refused: #{inspect(reason)}"
  end
end

# Refused when there is no agreement to withdraw, as at the start of a run.
withdrawn = fn admin, client, application, environment ->
  case Agreements.withdraw(admin, client, application, environment) do
    {:ok, agreement} -> %{withdrawn: agreement.id}
    {:error, reason} -> %{refused: inspect(reason)}
  end
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    database_awaited.()
    admin = Scope.for_person(administrator.())

    side = fn ->
      {Repo.get!(App, given.application_id), Repo.get!(Environment, given.environment_id)}
    end

    result =
      case given.action do
        "deploy" ->
          environment = served_by_shared.(admin, given.environment)

          deployments =
            Map.new(given.manifests, fn {name, manifest} ->
              image = Map.fetch!(given.images, name)

              case promoted_through.(admin, environment, image, manifest, "signin") do
                {:ok, deployment} ->
                  :ok = signin_removed.(admin, name)

                  {name,
                   %{
                     deployment: Map.take(deployment, [:id, :state, :object]),
                     application_id: deployment.application_id
                   }}

                {:error, reason} ->
                  raise "the deployment of #{name} was refused: #{inspect(reason)}"
              end
            end)

          %{deployments: deployments, environment_id: environment.id}

        "person" ->
          invited = fn ->
            case Ehos.People.invite_person(admin, given.email, & &1) do
              {:ok, person, {:link, token}} -> {person, token}
              {:ok, _person, other} -> raise "the invitation was delivered as #{inspect(other)}"
              {:error, reason} -> raise "the invitation was refused: #{inspect(reason)}"
            end
          end

          {person, _ended} = invited.()

          bindings =
            for role <- given.roles do
              application = RoleBindings.namespace(role)
              where = {:application, given.application_ids[application], given.environment_id}
              bound.(admin, person.id, role, where)
            end

          {_person, token} = invited.()
          %{person_id: person.id, bindings: bindings, sign_in: "/people/log-in/" <> token}

        "unbind" ->
          for id <- given.binding_ids, do: unbound.(admin, id)

        "agree" ->
          {application, environment} = side.()
          agreed.(admin, given.client, application, environment)

        "withdraw" ->
          {application, environment} = side.()
          withdrawn.(admin, given.client, application, environment)

        "refusals" ->
          person = Accounts.get_person_by_email(given.email)

          Repo.all(
            from e in Event,
              where:
                e.actor_id == ^person.id and e.action == "sign_in.authorize" and
                  e.outcome == :refused,
              select: e.reason
          )

        "grants" ->
          person =
            Accounts.get_person_by_email(given.email) ||
              raise "no person has the email the grants were asked of"

          Repo.all(
            from e in Event,
              where:
                e.actor_id == ^person.id and
                  e.action in ["role_binding.grant", "role_binding.revoke"],
              order_by: [asc: e.occurred_at, asc: e.id],
              select: %{
                action: e.action,
                outcome: e.outcome,
                reason: e.reason,
                role: e.details["role"],
                rule: e.details["rule"]
              }
          )
      end

    Jason.encode!(result)
  end)

IO.puts("BROWSER_SIGN_IN " <> printed)
