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
# - `"credentials"`, with `production`, `ephemeral`, `template` and `manifest`: removes the
#   ephemeral environments `isolation-pr-*` of ledger's that an interrupted run left over 15
#   minutes ago, since an application may have only a few; makes `ephemeral`, an ephemeral
#   environment of ledger's (D-98), from the template `template`, which it makes when there is
#   none; puts ledger's version in force there as it is in `production`, with the function a
#   deployment calls (D-154); binds one person,
#   `clerk@isolation.test`, invited on the first run, `ledger.clerk` in both, and issues them a
#   credential for each with the function sign-in calls, as their pages there would get one
#   (D-64). Prints both tokens. Nothing is deployed in `ephemeral`: what is tested is the
#   credential its pages get, which needs no workload.
# - `"remove"`, with `ephemeral`: removes that environment, as its application's deployer would.
#   Prints whether it was, or why it was refused, so a test's exit does not fail on it.

alias Ehos.Accounts
alias Ehos.Accounts.Scope
alias Ehos.Applications
alias Ehos.Credentials
alias Ehos.Credentials.Keys
alias Ehos.Deployments
alias Ehos.Environments
alias Ehos.Environments.Environment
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

deployed = fn admin, environment ->
  case promoted.(admin, environment, given.image, given.manifest) do
    {:ok, deployment} -> %{deployment: Map.take(deployment, [:id, :state, :object])}
    {:error, reason} -> raise "ledger's deployment was refused: #{inspect(reason)}"
  end
end

template_made = fn admin ->
  case Templates.create(admin, %{"name" => given.template}) do
    {:ok, template} -> template
    {:error, reason} -> raise "the template was refused: #{inspect(reason)}"
  end
end

ephemeral_made = fn admin, template, kept ->
  case Ehos.EnvironmentLifecycle.create_ephemeral(admin, %{
         "name" => given.ephemeral,
         "application" => "ledger",
         "template" => template.name
       }) do
    {:ok, environment} ->
      environment

    {:error, reason} ->
      raise "the ephemeral environment was refused: #{inspect(reason)}; " <>
              "leftovers not removed: #{inspect(kept)}"
  end
end

clerk_bound = fn admin, person, where ->
  case RoleBindings.bind(admin, person.id, "ledger.clerk", where) do
    {:ok, _binding} -> :ok
    {:error, :already_bound} -> :ok
  end
end

ephemeral_removed = fn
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
        "deploy" ->
          environment = served_by_shared.(admin, given.production)

          deployed.(admin, environment)

        "credentials" ->
          production = Environments.get_environment_by_name(given.production)

          {:ok, version, _created_or_known} =
            Applications.submit_manifest(admin, given.manifest)

          # Older than a run may last (the test's module timeout), so no running one loses its own;
          # one that cannot be removed is left to expire, and named if a new one is then refused.
          started_before = DateTime.add(DateTime.utc_now(), -15, :minute)

          leftovers =
            for %Environment{type: :ephemeral, name: "isolation-pr-" <> _run} = environment <-
                  Environments.list_environments(),
                environment.application_id == version.application_id,
                DateTime.before?(environment.inserted_at, started_before),
                do: environment

          kept =
            for environment <- leftovers,
                match?(
                  {:error, _refused},
                  Ehos.EnvironmentLifecycle.remove(admin, environment, environment.name)
                ),
                do: environment.name

          template = Templates.get_template_by_name(given.template) || template_made.(admin)
          ephemeral = ephemeral_made.(admin, template, kept)

          {:ok, _details} =
            Repo.transact(fn -> Applications.put_version_in_force(admin, version, ephemeral) end)

          email = "clerk@isolation.test"
          person = Accounts.get_person_by_email(email) || invite.(email)

          tokens =
            for {name, environment} <- [ephemeral: ephemeral, production: production],
                into: %{} do
              where = {:application, version.application_id, environment.id}

              :ok = clerk_bound.(admin, person, where)

              # As sign-in issues it to ledger's client there, `<application>/<environment>`.
              names = "ledger/#{environment.name}"
              {:ok, issued} = Credentials.issue_for_client(person, names, names, ["openid"])
              {name, issued.token}
            end

          %{tokens: tokens, ephemeral_type: ephemeral.type}

        "remove" ->
          ephemeral_removed.(admin, Environments.get_environment_by_name(given.ephemeral))
      end

    Jason.encode!(result)
  end)

IO.puts("ISOLATION " <> printed)
