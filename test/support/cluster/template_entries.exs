# Run by test/cluster/template_entries_test.exs and template_entries_full_test.exs (through
# Ehos.ClusterTemplateEntries) in the governance pod, with `bin/ehos eval`, after a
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
#   at most 200 for an application. Two people invited, each joined through the sign-in link the
#   console hands over and given a password of their own, since a template skips a person who has
#   not joined and only a password signs a terminal in: the developer, bound
#   `ehos.platform_operator` and `ehos.application_administrator` at the whole platform, who
#   registers ledger's build and makes and deploys to its previews, and the colleague, bound
#   nothing. Previews of an earlier run older than an hour are removed, so they do not hold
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

# What `decision` made, or the script stops, saying what was refused.
made = fn decision, what ->
  case decision do
    {:ok, made} -> made
    {:error, reason} -> raise "#{what} was refused: #{inspect(reason)}"
  end
end

# The template, made on the first run and kept, served by `trial`.
template_served = fn admin, trial ->
  template =
    Templates.get_template_by_name(template_name) ||
      made.(Templates.create(admin, %{"name" => template_name}), "the template")

  {:ok, _binding} = Ehos.Resources.bind_template(admin, template, trial)
  template
end

# What a preview's removal answers: whether there was one to remove.
removed = fn admin, name ->
  case Environments.get_environment_by_name(name) do
    nil ->
      false

    environment ->
      _removed = made.(Ehos.EnvironmentLifecycle.remove(admin, environment, name), name)
      true
  end
end

# Invited as the console invites when it sends no mail, which hands the inviter a sign-in link,
# not an invitation link (D-163); joined by following it, as its page signs them in; then given a
# password of their own, as the settings page sets it, since only a password signs a terminal in
# (D-89).
joined = fn admin, email ->
  token =
    case Ehos.People.invite_person(admin, email, & &1) do
      {:ok, _person, {:link, token}} -> token
      {:ok, _person, other} -> raise "the invitation was delivered as #{inspect(other)}"
      {:error, reason} -> raise "the invitation was refused: #{inspect(reason)}"
    end

  {person, _ended} = made.(Accounts.login_person_by_magic_link(token), "#{email}'s sign-in")

  # Well past the 12 characters a password needs, and nothing a form encoding mangles.
  password = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  attrs = %{"password" => password, "password_confirmation" => password}

  case Accounts.update_person_password(Scope.for_person(person), attrs) do
    {:ok, {joined, _ended}} -> {joined, password}
    {:error, _refused} -> raise "#{email}'s password was not set"
  end
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    database_awaited.()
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

          template = template_served.(admin, classified_trial.(admin))

          {developer, password} = joined.(admin, "developer-#{given.run}@template-entries.test")
          {colleague, _password} = joined.(admin, "colleague-#{given.run}@template-entries.test")

          for role <- ["ehos.platform_operator", "ehos.application_administrator"] do
            made.(RoleBindings.bind(admin, developer.id, role, :platform), role)
          end

          {:ok, earlier} = TemplateEntries.role_entries(admin, application.name, template.name)

          for %{entry: entry} <- earlier do
            {:ok, _removed} =
              TemplateEntries.remove_role_entry(admin, application.name, template.name, entry.id)
          end

          _entry =
            admin
            |> TemplateEntries.set_role_entry(
              application.name,
              template.name,
              colleague.id,
              "ledger.auditor"
            )
            |> made.("the role entry")

          _agreement =
            admin
            |> TemplateEntries.agree_people(application.name, template.name)
            |> made.("the people agreement")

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
          %{removed: removed.(admin, given.environment)}
      end

    Jason.encode!(result)
  end)

IO.puts("TEMPLATE_ENTRIES " <> printed)
