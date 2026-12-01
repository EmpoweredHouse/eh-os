# Run by test/cluster/events_closing_test.exs in the governance pod, with `bin/ehos eval`, after
# administrator.exs and environment.exs, and after a prelude that binds `action` and what it needs
# (Ehos.ClusterEvents). The release is not started there, so this opens the repository itself,
# reads the signing keys a credential is signed with, and starts Ehos.PubSub, which a decision
# broadcasts its moves on.
#
# - `action = "deploy"`, with `applications`, a list of `%{"image" => ..., "manifest" => ...}`:
#   each deployed to the environment `production` by the path D-105 leaves (`promoted`): a candidate
#   in `<application>-candidate`, a promotion and its approval by a process owner, who may put the
#   authority each manifest asks for in force (D-41: a publication and a subscription are both
#   authority). It prints each production deployment's application, id and state.
# - `action = "credentials"`, with `application` and `environments`: a clerk of `run`, bound
#   `<application>.clerk` on the application in each environment, and a credential issued to it
#   for each; it prints each environment's token. A credential lives ten minutes (D-33), so a test
#   asks for one just before it calls.
#
# It prints one line, `EVENTS <json>`.

alias Ehos.Accounts.Scope
alias Ehos.Applications
alias Ehos.Credentials
alias Ehos.Credentials.Keys
alias Ehos.Environments
alias Ehos.Repo
alias Ehos.RoleBindings

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, keys} = Keys.load(System.fetch_env!("SIGNING_KEYS_DIR"))
:ok = Keys.put(keys)
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

given = Map.new(binding())

deployed = fn admin, production, %{"image" => image, "manifest" => manifest} ->
  case promoted.(admin, production, image, manifest) do
    {:ok, deployment} ->
      application = Repo.get!(Applications.Application, deployment.application_id)
      %{application: application.name, id: deployment.id, state: deployment.state}

    {:error, reason} ->
      raise "the deployment of #{image} was refused: #{inspect(reason)}"
  end
end

clerk_bound = fn admin, person, application, where ->
  case RoleBindings.bind(admin, person.id, "#{application.name}.clerk", where) do
    {:ok, _binding} -> :ok
    {:error, :already_bound} -> :ok
    {:error, reason} -> raise "#{application.name}.clerk was not bound: #{inspect(reason)}"
  end
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    admin = Scope.for_person(administrator.())

    result =
      case given.action do
        "deploy" ->
          production = served_by_shared.(admin, "production")

          Enum.map(given.applications, &deployed.(admin, production, &1))

        "credentials" ->
          application = Applications.get_application_by_name(given.application)
          clerk = "events-clerk-#{given.run}@events.test"
          person = Ehos.Accounts.get_person_by_email(clerk) || invite.(clerk)

          Map.new(given.environments, fn name ->
            environment = Environments.get_environment_by_name(name)
            where = {:application, application.id, environment.id}

            :ok = clerk_bound.(admin, person, application, where)

            {:ok, issued} = Credentials.issue(Scope.for_person(person), where)
            {name, issued.token}
          end)
      end

    Jason.encode!(result)
  end)

IO.puts("EVENTS " <> printed)
