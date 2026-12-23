# Run by test/cluster/utility_service_test.exs in the governance pod, with `bin/ehos eval`, after a
# prelude that binds `action` and what it needs, administrator.exs and environment.exs. What the
# prelude binds is read from `binding()`, since this file is compiled whole and each action binds
# only its own. The release is not started there: it opens the repository itself, as Ehos.Release
# does, and starts Ehos.PubSub, which a decision broadcasts its moves on. It prints one line,
# `UTILITY_SERVICE <json>`.
#
# D-175 (#1599): a utility service is deployed and promoted by the paths an application takes,
# through the functions the console calls, so each is decided and recorded as it is there:
#
# - `"promote"`, with `ehos_yaml` (the service's file), `image` and `production`: writes the
#   service's manifest from its file as the console's upload does; deploys the image as the
#   platform's administrator to `<service>-candidate`, an ephemeral environment of the service's
#   made from the template `candidates`, and waits until it is active (`candidate_in`,
#   environment.exs); asks to
#   promote it to `production`, served by `shared`, and approves it as the service's process
#   owner, `service-owner@ehos.test`, invited on the first run and bound `ehos.process_owner` on
#   the service and `ehos.registrar` on it in `production` (D-105, D-119). Prints the candidate's
#   and production's deployments, and a credential for EHOS's API of a person bound
#   `ehos.log_reader` on the service in `production`, which never reaches the log.
# - `"caller"`, with `manifest` (an application's, which asks for the service), `caller_name`
#   (its name), `image` and `production`: deploys it to `<application>-candidate` and promotes it to `production`, as
#   `promoted_through` (environment.exs) does for any application, and removes that candidate's
#   environment. Prints production's deployment.
# - `"agree"` and `"withdraw"`, with `service`, `caller` and `production`: gives or withdraws the
#   service agreement that `caller` may call `service` there, as the service's tab does (D-175).
#   Prints whether it was, or why it was refused, so a run that finds none to withdraw, or no
#   service or caller yet, goes on.
# - `"agree_application"` and `"withdraw_application"`, with the same: gives or withdraws the
#   application's side of that service agreement, as the caller's tab does (D-175, #1619): the
#   service names a host outside, so the service agreement holds only once that side agrees.
# - `"preview"`, with `template`, `service`, `caller`, `production`, `preview`, `image` and
#   `manifest` (the caller's): D-188's path to a copy (#1790). Sets the service entry on
#   `template`, made on the first run, for `caller` and `service` from `production`, and gives its
#   application's side for the hosts the service names there, as the service's page and Approvals
#   do. Makes `preview`, an ephemeral environment of `caller` from `template`, removing one an
#   earlier run left first, and deploys `image` with `manifest` there, as the console does. Prints
#   the caller's deployment there and each copy in force there.
# - `"developer"`, with `caller`, `template` and `run` (a number unique to the test run): a person
#   invited as the console invites when it sends no mail, joined through the sign-in link it hands
#   over, and given a password of their own, as the settings page sets it, since only a password
#   signs a terminal in (D-89); bound `ehos.platform_operator` on the service `converter` alone,
#   which deploys it, the service's side, and `ehos.process_owner` on `caller`, which approves its
#   releases, the application's side (#1789). Makes
#   `template` on the first run, and removes a service entry an earlier run left on it for `caller`.
#   Prints the person's id, address and password: the password is a credential, and the test never
#   prints it.
# - `"entries"`, with `caller` and `template`: the service entries `template` holds for `caller`,
#   as EHOS reads them, each with its service, source, the id of the person who set it, the hosts
#   its application's side agreed to and the id of the person who agreed.
# - `"remove"`, with `ephemeral`: removes that environment. Prints whether it was, or why it was
#   refused, so a test's exit does not fail on it.

alias Ehos.Accounts
alias Ehos.Accounts.Scope
alias Ehos.Applications
alias Ehos.Applications.EhosYaml
alias Ehos.Credentials
alias Ehos.Credentials.Keys
alias Ehos.Deployments
alias Ehos.Deployments.Deployment
alias Ehos.Environments
alias Ehos.Environments.Templates
alias Ehos.Promotions
alias Ehos.Repo
alias Ehos.RoleBindings
alias Ehos.Services.Agreements
alias Ehos.TemplateEntries

import Ecto.Query, only: [from: 2]

given = Map.new(binding())

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, keys} = Keys.load(System.fetch_env!("SIGNING_KEYS_DIR"))
:ok = Keys.put(keys)
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

deployment = fn d ->
  Map.take(d, [:id, :state, :image_digest, :manifest_digest, :environment_id, :object])
end

bound = fn admin, person, role, where ->
  case RoleBindings.bind(admin, person.id, role, where) do
    {:ok, _binding} -> :ok
    {:error, :already_bound} -> :ok
  end
end

promoted = fn admin ->
  {:ok, manifest} = EhosYaml.service_manifest(given.ehos_yaml)

  # In `converter-candidate`, made from the template `candidates`, as an application's candidate
  # is (environment.exs): one an earlier run left runs again, or is waited for while it goes.
  candidate = candidate_in.(admin, manifest, given.image, "candidate")
  service = Repo.get!(Applications.Application, candidate.application_id)
  production = served_by_shared.(admin, given.production)

  email = "service-owner@ehos.test"
  owner = Accounts.get_person_by_email(email) || invite.(email)
  bound.(admin, owner, "ehos.process_owner", {:application, service.id})
  bound.(admin, owner, "ehos.registrar", {:application, service.id, production.id})

  {:ok, promotion} = Promotions.request(admin, service.name, candidate.id, production.name)
  {:ok, approved} = Promotions.approve(Scope.for_person(owner), promotion.id)

  reader = invite.("service-reader-#{System.system_time(:microsecond)}@ehos.test")
  bound.(admin, reader, "ehos.log_reader", {:application, service.id, production.id})
  {:ok, issued} = Credentials.issue(Scope.for_person(reader), :ehos)

  %{
    application: service.name,
    kind: service.kind,
    candidate: deployment.(candidate),
    production: deployment.(approved.deployment),
    promotion: %{id: approved.id, state: approved.state},
    token: issued.token
  }
end

caller = fn admin ->
  production = served_by_shared.(admin, given.production)

  in_production =
    case promoted_through.(admin, production, given.image, given.manifest, "candidate") do
      {:ok, in_production} -> in_production
      refused -> raise "the caller was not promoted: #{inspect(refused)}"
    end

  # Its candidate's environment goes once it is promoted, so the module holds one ephemeral
  # environment of the installation's six at a time, as browser_sign_in.exs does.
  name = given.caller_name <> "-candidate"

  with %Environments.Environment{} = candidate <- Environments.get_environment_by_name(name),
       {:error, reason} <- Ehos.EnvironmentLifecycle.remove(admin, candidate, name) do
    raise "#{name} was not removed: #{inspect(reason)}"
  end

  %{production: deployment.(in_production)}
end

agreement = fn admin, decide ->
  # Before the first run's service or caller exists, there is nothing to decide.
  with %{} = service <- Applications.get_application_by_name(given.service),
       %{} = calling <- Applications.get_application_by_name(given.caller),
       %{} = production <- Environments.get_environment_by_name(given.production),
       {:ok, _agreement} <- decide.(admin, service.id, calling.id, production.id) do
    %{decided: true}
  else
    nil -> %{refused: ":not_found"}
    {:error, reason} -> %{refused: inspect(reason)}
  end
end

# The application's side agrees to the hosts the service names there, as its tab shows them.
agreed_to_hosts = fn admin, service_id, caller_id, environment_id ->
  environment = Environments.get_environment_by_name(given.production)
  [%{hosts: hosts}] = Agreements.hosts_through(environment, [given.service])
  Agreements.agree_for_application(admin, service_id, caller_id, environment_id, hosts)
end

# The template, made on the first run, with the service entry and its application's side.
entry_given = fn admin ->
  template =
    Templates.get_template_by_name(given.template) ||
      case Templates.create(admin, %{"name" => given.template}) do
        {:ok, template} -> template
        {:error, reason} -> raise "the template #{given.template} was refused: #{inspect(reason)}"
      end

  {:ok, listed} =
    TemplateEntries.set_service_entry(
      admin,
      given.caller,
      template.name,
      given.service,
      given.production
    )

  # The converter names a host outside: the copy is skipped until the application's side agrees.
  {:ok, _agreed} =
    TemplateEntries.agree_service_entry(
      admin,
      given.caller,
      template.name,
      given.service,
      listed.hosts
    )

  template
end

# A new preview each run: one an earlier run left is removed first, so the copy in it is the one
# this run's deployment makes.
preview_environment = fn admin, template ->
  with %Environments.Environment{} = left <- Environments.get_environment_by_name(given.preview),
       {:error, reason} <- Ehos.EnvironmentLifecycle.remove(admin, left, given.preview) do
    raise "#{given.preview}, left by an earlier run, was not removed: #{inspect(reason)}"
  end

  created_ephemeral.(admin, %{
    "name" => given.preview,
    "application" => given.caller,
    "template" => template.name
  })
end

previewed = fn admin ->
  template = entry_given.(admin)
  preview = preview_environment.(admin, template)

  calling =
    case Deployments.deploy(admin, preview, given.image, given.manifest) do
      {:ok, deployment} -> active.(deployment)
      {:error, reason} -> raise "the caller's preview was refused: #{inspect(reason)}"
    end

  in_force = Deployment.in_force()

  copies =
    Repo.all(
      from d in Deployment,
        where:
          d.environment_id == ^preview.id and d.state in ^in_force and
            not is_nil(d.from_template_id)
    )

  %{caller: deployment.(calling), copies: Enum.map(copies, deployment)}
end

# Invited as the console invites when it sends no mail, which hands the inviter a sign-in link
# (D-163); joined by following it; then given a password of their own, as the settings page sets it.
joined = fn admin, email ->
  token =
    case Ehos.People.invite_person(admin, email, & &1) do
      {:ok, _person, {:link, token}} -> token
      other -> raise "#{email} was not invited by a link: #{inspect(elem(other, 0))}"
    end

  {:ok, {person, _ended}} = Accounts.login_person_by_magic_link(token)
  # Well past the 12 characters a password needs, and nothing a form encoding mangles.
  password = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
  attrs = %{"password" => password, "password_confirmation" => password}

  case Accounts.update_person_password(Scope.for_person(person), attrs) do
    {:ok, {joined, _ended}} -> {joined, password}
    {:error, _refused} -> raise "#{email}'s password was not set"
  end
end

developer = fn admin ->
  calling = Applications.get_application_by_name(given.caller) || raise "no #{given.caller}"
  service = Applications.get_application_by_name("converter") || raise "no converter"

  template =
    Templates.get_template_by_name(given.template) ||
      case Templates.create(admin, %{"name" => given.template}) do
        {:ok, template} -> template
        {:error, reason} -> raise "the template #{given.template} was refused: #{inspect(reason)}"
      end

  {:ok, left} = TemplateEntries.service_entries(admin, calling.name, template.name)

  for %{service: service} <- left do
    {:ok, _removed} =
      TemplateEntries.remove_service_entry(admin, calling.name, template.name, service)
  end

  {person, password} = joined.(admin, "developer-#{given.run}@utility-service.test")
  bound.(admin, person, "ehos.platform_operator", {:application, service.id})
  bound.(admin, person, "ehos.process_owner", {:application, calling.id})

  %{id: person.id, email: person.email, password: password}
end

entries = fn admin ->
  {:ok, listed} = TemplateEntries.service_entries(admin, given.caller, given.template)

  for entry <- listed do
    %{
      service: entry.service,
      source: entry.source,
      set_by_id: entry.entry.set_by_id,
      application_agreed_by_id: entry.entry.application_agreed_by_id,
      application_hosts: entry.entry.application_hosts
    }
  end
end

removed = fn
  _admin, nil ->
    %{removed: false}

  admin, environment ->
    case Ehos.EnvironmentLifecycle.remove(admin, environment, given.ephemeral) do
      {:ok, _removed} -> %{removed: true}
      {:error, reason} -> %{refused: inspect(reason)}
    end
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    database_awaited.()
    admin = Scope.for_person(administrator.())

    result =
      case given.action do
        "promote" -> promoted.(admin)
        "caller" -> caller.(admin)
        "agree" -> agreement.(admin, &Agreements.agree/4)
        "withdraw" -> agreement.(admin, &Agreements.withdraw/4)
        "agree_application" -> agreement.(admin, agreed_to_hosts)
        "withdraw_application" -> agreement.(admin, &Agreements.withdraw_for_application/4)
        "preview" -> previewed.(admin)
        "developer" -> developer.(admin)
        "entries" -> entries.(admin)
        "remove" -> removed.(admin, Environments.get_environment_by_name(given.ephemeral))
      end

    Jason.encode!(result)
  end)

IO.puts("UTILITY_SERVICE " <> printed)
