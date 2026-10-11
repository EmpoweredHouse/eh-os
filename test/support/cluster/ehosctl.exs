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
#   installation (D-82, D-90), the colleague bound nothing. Prints each one's id, address and
#   password: the password is a credential, and the test never prints it.
# - `"clerk"`, with `person_id`: `ledger.clerk` bound to that person in ledger/production, once
#   ledger is deployed there.
# - `"console"`, with `person_id` and `refuse`: what that person is refused through the console,
#   `"credential"` a credential for ledger/production (the Credentials page), `"installation"` the
#   installation's reading (the Installation page). Prints every refusal of that kind recorded for
#   them, through any surface, oldest first, and the ids of ledger and of production.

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

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    admin = Scope.for_person(administrator.())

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

        "clerk" ->
          {application, environment} = ledger_in_production.()
          where = {:application, application.id, environment.id}

          case RoleBindings.bind(admin, given.person_id, "ledger.clerk", where) do
            {:ok, binding} -> %{bound: binding.id}
            {:error, reason} -> raise "ledger.clerk was not bound: #{inspect(reason)}"
          end

        "console" ->
          {application, environment} = ledger_in_production.()
          person = Accounts.get_person!(given.person_id)
          console = Scope.for_person(person)

          {action, refused} =
            case given.refuse do
              "credential" ->
                where = {:application, application.id, environment.id}
                {"credential.issue", Credentials.issue(console, where)}

              "installation" ->
                {"installation.read", Installation.read(console)}
            end

          refusals =
            Repo.all(
              from e in Event,
                where: e.actor_id == ^person.id and e.outcome == :refused and e.action == ^action,
                order_by: [asc: e.occurred_at],
                select:
                  map(e, [
                    :id,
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

          %{
            # What the console was answered; never what it was given when allowed, a credential.
            console:
              case refused do
                {:error, reason} -> inspect(reason)
                {:ok, _given} -> "allowed"
              end,
            refusals: refusals,
            application_id: application.id,
            environment_id: environment.id
          }
      end

    Jason.encode!(result)
  end)

IO.puts("EHOSCTL " <> printed)
