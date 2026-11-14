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
# - `"promote"`, with `ehos_yaml` (the service's file), `image`, `ephemeral` and `production`:
#   writes the service's manifest from its file as the console's upload does; makes `ephemeral`,
#   an ephemeral environment of the service's from the template `candidates` (environment.exs),
#   deploys the image there as the platform's administrator and waits until it is active; asks to
#   promote it to `production`, served by `shared`, and approves it as the service's process
#   owner, `service-owner@ehos.test`, invited on the first run and bound `ehos.process_owner` on
#   the service and `ehos.registrar` on it in `production` (D-105, D-119). Prints the candidate's
#   and production's deployments, and a credential for EHOS's API of a person bound
#   `ehos.log_reader` on the service in `production`, which never reaches the log.
# - `"remove"`, with `ephemeral`: removes that environment. Prints whether it was, or why it was
#   refused, so a test's exit does not fail on it.

alias Ehos.Accounts
alias Ehos.Accounts.Scope
alias Ehos.Applications
alias Ehos.Applications.EhosYaml
alias Ehos.Credentials
alias Ehos.Credentials.Keys
alias Ehos.Deployments
alias Ehos.Environments
alias Ehos.Environments.Templates
alias Ehos.Promotions
alias Ehos.Repo
alias Ehos.RoleBindings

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

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    admin = Scope.for_person(administrator.())

    result =
      case given.action do
        "promote" ->
          {:ok, manifest} = EhosYaml.service_manifest(given.ehos_yaml)
          {:ok, version, _created_or_known} = Applications.submit_manifest(admin, manifest)
          service = Repo.get!(Applications.Application, version.application_id)

          # The template a candidate's ephemeral environment is made from (environment.exs).
          template =
            Templates.get_template_by_name("candidates") ||
              case Templates.create(admin, %{"name" => "candidates"}) do
                {:ok, template} ->
                  template

                {:error, reason} ->
                  raise "the template candidates was refused: #{inspect(reason)}"
              end

          {:ok, _binding} =
            Ehos.Resources.bind_template(admin, template, classified_trial.(admin))

          # One an interrupted run left is used again.
          ephemeral =
            Environments.get_environment_by_name(given.ephemeral) ||
              case Ehos.EnvironmentLifecycle.create_ephemeral(admin, %{
                     "name" => given.ephemeral,
                     "application" => service.name,
                     "template" => template.name
                   }) do
                {:ok, made} -> made
                {:error, reason} -> raise "#{given.ephemeral} was refused: #{inspect(reason)}"
              end

          candidate =
            case Deployments.deploy(admin, ephemeral, given.image, manifest) do
              {:ok, made} -> active.(made)
              {:error, reason} -> raise "the service was refused there: #{inspect(reason)}"
            end

          production = served_by_shared.(admin, given.production)

          email = "service-owner@ehos.test"
          owner = Accounts.get_person_by_email(email) || invite.(email)
          bound.(admin, owner, "ehos.process_owner", {:application, service.id})
          bound.(admin, owner, "ehos.registrar", {:application, service.id, production.id})

          {:ok, promotion} =
            Promotions.request(admin, service.name, candidate.id, production.name)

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

        "remove" ->
          case Environments.get_environment_by_name(given.ephemeral) do
            nil ->
              %{removed: false}

            environment ->
              case Ehos.EnvironmentLifecycle.remove(admin, environment, given.ephemeral) do
                {:ok, _removed} -> %{removed: true}
                {:error, reason} -> %{refused: inspect(reason)}
              end
          end
      end

    Jason.encode!(result)
  end)

IO.puts("UTILITY_SERVICE " <> printed)
