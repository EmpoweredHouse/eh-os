# Run by test/cluster/template_entries_test.exs in the governance pod, with `bin/ehos eval`, after a
# prelude that binds `action` and what it needs, administrator.exs and environment.exs. What the
# prelude binds is read from `binding()`, since this file is compiled whole and each action binds
# only its own. The release is not started there: it opens the repository itself, as Ehos.Release
# does, and starts Ehos.PubSub, which a decision broadcasts on. It prints one line,
# `TEMPLATE_ENTRIES <json>`.
#
# Everything goes through the functions the console calls, as the platform's administrator, so each
# is decided and recorded as it is there (D-161):
#
# - `"entries"`, with `run` (a number unique to the test run) and `manifest` (ehos-ledger's): ledger
#   registered from the manifest, and the template `role-entries`, served by `trial`
#   (environment.exs), holding for ledger one role entry, `ledger.auditor` for a colleague, and the
#   standing people agreement; the entries earlier runs left removed first, since a template holds
#   at most 200 for an application. Two people invited, each joining with a password of their own,
#   as the invitation's page takes it, since a template skips a person who has not joined: the
#   developer, bound `ehos.platform_operator` and `ehos.application_administrator` at the whole
#   platform, who registers ledger's build and makes and deploys to its previews, and the colleague,
#   bound nothing. Previews of an earlier run older than an hour are removed, so they do not hold
#   ledger's ephemeral environments. Prints the developer's id, address and password, which is a
#   credential the test never prints, and the colleague's id.
# - `"given"`, with `environment`: what that preview holds from where it came from: whether it was
#   made with its template's entries, each role binding there (its person, role and whether a
#   template gave it), and each people agreement there (whether a template gave it, and whether it
#   is withdrawn).
# - `"remove"`, with `environment`: that preview removed, as the console removes one, when it is
#   there.

alias Ehos.Accounts
alias Ehos.Accounts.Scope
alias Ehos.Applications
alias Ehos.Authority.RoleBinding
alias Ehos.Environments
alias Ehos.Environments.Templates
alias Ehos.People.Agreement
alias Ehos.Repo
alias Ehos.RoleBindings
alias Ehos.TemplateEntries

import Ecto.Query

given = Map.new(binding())

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

template_name = "role-entries"

# Invited as the console invites when it sends no mail, then joined through the invitation's link
# with a password of their own, as the invitation's page takes it (D-163).
joined = fn admin, email ->
  {person, token} =
    case Ehos.People.invite_person(admin, email, & &1) do
      {:ok, person, {:link, token}} -> {person, token}
      {:ok, _person, other} -> raise "the invitation was delivered as #{inspect(other)}"
      {:error, reason} -> raise "the invitation was refused: #{inspect(reason)}"
    end

  # Well past the 12 characters a password needs, and nothing a form encoding mangles.
  password = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  case Accounts.accept_invitation(token, %{
         "password" => password,
         "password_confirmation" => password
       }) do
    {:ok, _accepted} -> {person, password}
    {:error, _refused} -> raise "#{email} did not join"
  end
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    admin = Scope.for_person(administrator.())

    result =
      case given.action do
        "entries" ->
          {:ok, version, _known} = Applications.submit_manifest(admin, given.manifest)
          application = Repo.get!(Applications.Application, version.application_id)

          # Older than a run may last, so no running one loses its own.
          started_before = DateTime.add(DateTime.utc_now(), -60, :minute)

          for %{type: :ephemeral, name: name} = leftover <- Environments.list_environments(),
              leftover.application_id == application.id,
              name =~ ~r/\Aledger-(without|with|made)-[0-9]+\z/,
              DateTime.before?(leftover.inserted_at, started_before) do
            Ehos.EnvironmentLifecycle.remove(admin, leftover, leftover.name)
          end

          trial = classified_trial.(admin)

          template =
            Templates.get_template_by_name(template_name) ||
              case Templates.create(admin, %{"name" => template_name}) do
                {:ok, template} -> template
                {:error, reason} -> raise "the template was refused: #{inspect(reason)}"
              end

          {:ok, _binding} = Ehos.Resources.bind_template(admin, template, trial)

          {developer, password} = joined.(admin, "developer-#{given.run}@template-entries.test")
          {colleague, _password} = joined.(admin, "colleague-#{given.run}@template-entries.test")

          for role <- ["ehos.platform_operator", "ehos.application_administrator"] do
            case RoleBindings.bind(admin, developer.id, role, :platform) do
              {:ok, _binding} -> :ok
              {:error, reason} -> raise "#{role} was not bound: #{inspect(reason)}"
            end
          end

          {:ok, earlier} = TemplateEntries.role_entries(admin, application.name, template.name)

          for %{entry: entry} <- earlier do
            {:ok, _removed} =
              TemplateEntries.remove_role_entry(admin, application.name, template.name, entry.id)
          end

          case TemplateEntries.set_role_entry(
                 admin,
                 application.name,
                 template.name,
                 colleague.id,
                 "ledger.auditor"
               ) do
            {:ok, _entry} -> :ok
            {:error, reason} -> raise "the role entry was refused: #{inspect(reason)}"
          end

          case TemplateEntries.agree_people(admin, application.name, template.name) do
            {:ok, _agreement} -> :ok
            {:error, reason} -> raise "the people agreement was refused: #{inspect(reason)}"
          end

          %{
            template: template.name,
            developer: %{id: developer.id, email: developer.email, password: password},
            colleague: %{id: colleague.id}
          }

        "given" ->
          environment = Environments.get_environment_by_name(given.environment)

          bindings =
            Repo.all(
              from b in RoleBinding,
                where: b.environment_id == ^environment.id,
                order_by: [b.role, b.principal_id],
                select: %{
                  person_id: b.principal_id,
                  role: b.role,
                  from_template: not is_nil(b.from_template_id)
                }
            )

          agreements =
            Repo.all(
              from a in Agreement,
                where: a.environment_id == ^environment.id,
                select: %{
                  from_template: not is_nil(a.from_template_id),
                  withdrawn: not is_nil(a.withdrawn_at)
                }
            )

          %{
            template_entries: environment.template_entries,
            role_bindings: bindings,
            people_agreements: agreements
          }

        "remove" ->
          case Environments.get_environment_by_name(given.environment) do
            nil ->
              %{removed: false}

            environment ->
              {:ok, _removed} =
                Ehos.EnvironmentLifecycle.remove(admin, environment, environment.name)

              %{removed: true}
          end
      end

    Jason.encode!(result)
  end)

IO.puts("TEMPLATE_ENTRIES " <> printed)
