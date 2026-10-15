# Run by test/cluster/isolation_test.exs in the governance pod, with `bin/ehos eval`, after a prelude
# that binds `action` and what it needs, administrator.exs and environment.exs. What the prelude
# binds is read from `binding()`, since this file is compiled whole and each action binds only its
# own. The release is not started there: it opens the repository itself, as Ehos.Release does, and
# reads the signing keys the server reads. It prints one line, `ISOLATION <json>`.
#
# Everything goes through the functions the console calls, as the platform's administrator, so each
# is decided and recorded as it is there:
#
# - `"deploy"`, with `production`, `image` and `manifest` (an `ehos.manifest/v2`): deploys the image
#   as ledger in the production environment `production`, served by `shared` (environment.exs).
#   Prints the deployment.
# - `"credentials"`, with `production`, `ephemeral`, `template` and `run`: makes `ephemeral`, an
#   ephemeral environment of ledger's (D-98), from the template `template`, which it makes when
#   there is none; puts ledger's version in force there as it is in `production`; invites a person,
#   binds them `ledger.clerk` in both, and issues them a credential for each, as their pages there
#   would get one (D-64). Prints both tokens. Nothing is deployed in `ephemeral`: what is tested is
#   the credential its pages get, which needs no workload.
# - `"remove"`, with `ephemeral`: removes that environment, as its application's deployer would.

alias Ehos.Accounts.Scope
alias Ehos.Applications
alias Ehos.Credentials
alias Ehos.Credentials.Keys
alias Ehos.Deployments
alias Ehos.Environments
alias Ehos.Environments.Templates
alias Ehos.Repo
alias Ehos.RoleBindings

given = Map.new(binding())

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

{:ok, keys} = Keys.load(System.fetch_env!("SIGNING_KEYS_DIR"))
:ok = Keys.put(keys)

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    admin = Scope.for_person(administrator.())

    result =
      case given.action do
        "deploy" ->
          environment = served_by_shared.(admin, given.production)

          case Deployments.deploy(admin, environment, given.image, given.manifest) do
            {:ok, deployment} -> %{deployment: Map.take(deployment, [:id, :state, :object])}
            {:error, reason} -> raise "ledger's deployment was refused: #{inspect(reason)}"
          end

        "credentials" ->
          production = Environments.get_environment_by_name(given.production)

          template =
            Templates.get_template_by_name(given.template) ||
              case Templates.create(admin, %{"name" => given.template}) do
                {:ok, template} -> template
                {:error, reason} -> raise "the template was refused: #{inspect(reason)}"
              end

          ephemeral =
            case Environments.create_ephemeral(admin, %{
                   "name" => given.ephemeral,
                   "application" => "ledger",
                   "template" => template.name
                 }) do
              {:ok, environment} ->
                environment

              {:error, reason} ->
                raise "the ephemeral environment was refused: #{inspect(reason)}"
            end

          {:ok, version, _created_or_known} =
            Applications.submit_manifest(admin, given.manifest)

          {:ok, _in_force} = Applications.activate(admin, version, ephemeral)

          person = invite.("isolation-#{given.run}@isolation.test")

          tokens =
            for {name, environment} <- [ephemeral: ephemeral, production: production],
                into: %{} do
              where = {:application, version.application_id, environment.id}
              {:ok, _binding} = RoleBindings.bind(admin, person.id, "ledger.clerk", where)
              {:ok, issued} = Credentials.issue(Scope.for_person(person), where)
              {name, issued.token}
            end

          %{tokens: tokens, ephemeral_type: ephemeral.type, owner: version.application_id}

        "remove" ->
          case Environments.get_environment_by_name(given.ephemeral) do
            nil ->
              %{removed: false}

            environment ->
              {:ok, _removed} = Environments.remove(admin, environment, given.ephemeral)
              %{removed: true}
          end
      end

    Jason.encode!(result)
  end)

IO.puts("ISOLATION " <> printed)
