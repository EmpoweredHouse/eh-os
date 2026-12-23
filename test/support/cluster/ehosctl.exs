# Run by test/cluster/ehosctl_test.exs in the governance pod, with `bin/ehos eval`, after a prelude
# that binds `action` and what it needs, administrator.exs and environment.exs. What the prelude
# binds is read from `binding()`, since this file is compiled whole and each action binds only its
# own. The release is not started there: it reads the signing keys the server reads, starts
# Ehos.PubSub, which a binding and a decision broadcast on, and opens the repository itself, as
# Ehos.Release does. It prints one line, `EHOSCTL <json>`.
#
# Everything goes through the functions the console calls, so each is decided and recorded as it
# is there:
#
# - `"people"`, with `run` (a number unique to the test run): the environment `production`,
#   served by `shared` (environment.exs); two people invited, each with a password they set
#   themselves, as the settings page sets it, since only a password signs a terminal in (D-89);
#   the developer bound `ehos.platform_operator` and `ehos.application_administrator` at the
#   whole platform, which deploy ledger there, register its first version and read the
#   installation (D-82, D-90), the colleague nothing at the platform. Prints each one's id, address
#   and password: the password is a credential, and the test never prints it.
# - `"candidate_environment"`, with `manifest`: ledger's ephemeral environment `ledger-candidate`,
#   made from the template `candidates`, served by `trial` (environment.exs, D-108), for the
#   developer's `ehosctl deploy`. Prints its name.
# - `"promote"`, with `candidate_id`: that deployment, once active, promoted to `production` and
#   approved by a process owner (environment.exs, D-105), until `ehosctl promote` exists
#   (EmpoweredHouse/ehos-tools#246). Prints the production deployment's id.
# - `"bind"`, with `person_id` and `role`: that role of ledger bound to that person in
#   ledger/production, once ledger is deployed there.
# - `"credential"`, with `person_id`: a credential for ledger/production issued to that person as
#   the Credentials page issues it, then every decision on a credential recorded for them, through
#   any surface, oldest first. Prints the credential, which the test never prints, its
#   capabilities, and those decisions.
# - `"console"`, with `person_id`: the installation's reading refused to that person through the
#   console (the Installation page). Prints what the console was answered and every refusal of
#   that reading recorded for them, through any surface, oldest first.

alias Ehos.Accounts
alias Ehos.Accounts.Scope
alias Ehos.Applications.Application, as: App
alias Ehos.Audit.Event
alias Ehos.Credentials
alias Ehos.Credentials.Keys
alias Ehos.Environments.Environment
alias Ehos.Installation
alias Ehos.Repo
alias Ehos.RoleBindings

import Ecto.Query

given = Map.new(binding())

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, keys} = Keys.load(System.fetch_env!("SIGNING_KEYS_DIR"))
:ok = Keys.put(keys)
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

promoted_deployment = fn admin, candidate, production ->
  case approved.(admin, candidate, production) do
    {:ok, deployment} -> %{deployment: deployment.id}
    {:error, reason} -> raise "the promotion was refused: #{inspect(reason)}"
  end
end

bound = fn admin, person_id, role, where ->
  case RoleBindings.bind(admin, person_id, role, where) do
    {:ok, binding} -> %{bound: binding.id}
    {:error, reason} -> raise "#{role} was not bound: #{inspect(reason)}"
  end
end

issued_credential = fn person, where ->
  case Credentials.issue(Scope.for_person(person), where) do
    {:ok, issued} -> issued
    {:error, reason} -> raise "the credential was refused: #{inspect(reason)}"
  end
end

# What the console was answered; never what it was given, were it allowed.
console_answer = fn person ->
  case Installation.read(Scope.for_person(person)) do
    {:error, reason} -> inspect(reason)
    {:ok, _reading} -> "allowed"
  end
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    database_awaited.()
    admin = Scope.for_person(administrator.())

    # The decisions on `action` recorded for `person`, with these outcomes, oldest first.
    events = fn person, action, outcomes ->
      Repo.all(
        from e in Event,
          where: e.actor_id == ^person.id and e.action == ^action and e.outcome in ^outcomes,
          order_by: [asc: e.occurred_at],
          select:
            map(e, [
              :actor_id,
              :via,
              :action,
              :capability,
              :outcome,
              :reason,
              :application_id,
              :environment_id,
              :subject_id,
              :details
            ])
      )
    end

    ledger_in_production = fn ->
      {Repo.get_by!(App, name: "ledger"), Repo.get_by!(Environment, name: "production")}
    end

    result =
      case given.action do
        "people" ->
          _environment = served_by_shared.(admin, "production")

          person = fn name, roles ->
            person = invite.("#{name}-#{given.run}@ehosctl.test")
            # Well past the 12 characters a password needs, and nothing a form encoding mangles.
            password = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

            case Accounts.update_person_password(Scope.for_person(person), %{
                   "password" => password,
                   "password_confirmation" => password
                 }) do
              {:ok, _changed} -> :ok
              {:error, _refused} -> raise "#{name}'s password was not set"
            end

            for role <- roles do
              case RoleBindings.bind(admin, person.id, role, :platform) do
                {:ok, _binding} -> :ok
                {:error, reason} -> raise "#{role} was not bound: #{inspect(reason)}"
              end
            end

            %{id: person.id, email: person.email, password: password}
          end

          %{
            developer:
              person.("developer", ["ehos.platform_operator", "ehos.application_administrator"]),
            colleague: person.("colleague", [])
          }

        # D-105: production is reached by promotion; `ehosctl deploy` deploys the candidate.
        "candidate_environment" ->
          {environment, _version} = candidate_environment.(admin, given.manifest)
          %{environment: environment.name}

        "promote" ->
          candidate = active.(Repo.get!(Ehos.Deployments.Deployment, given.candidate_id))
          production = served_by_shared.(admin, "production")

          promoted_deployment.(admin, candidate, production)

        "bind" ->
          {application, environment} = ledger_in_production.()
          where = {:application, application.id, environment.id}

          bound.(admin, given.person_id, given.role, where)

        "credential" ->
          {application, environment} = ledger_in_production.()
          person = Accounts.get_person!(given.person_id)
          where = {:application, application.id, environment.id}

          issued = issued_credential.(person, where)

          %{
            token: issued.token,
            capabilities: issued.capabilities,
            decisions: events.(person, "credential.issue", [:allowed, :refused])
          }

        "console" ->
          person = Accounts.get_person!(given.person_id)

          %{
            console: console_answer.(person),
            refusals: events.(person, "installation.read", [:refused])
          }
      end

    Jason.encode!(result)
  end)

IO.puts("EHOSCTL " <> printed)
