# Run by test/cluster/events_closing_test.exs and mcp_test.exs in the governance pod, with `bin/ehos eval`, after
# administrator.exs and environment.exs, and after a prelude that binds `action` and what it needs
# (Ehos.ClusterEvents). The release is not started there, so this opens the repository itself,
# reads the signing keys a credential is signed with, and starts Ehos.PubSub, which a decision
# broadcasts its moves on.
#
# - `action = "deploy"`, with `applications`, a list of
#   `%{"image" => ..., "manifest" => ..., "assistant" => ...}`: each deployed to the environment
#   `production` by the path D-105 leaves (`promoted`): a candidate in `<application>-candidate`
#   that carries its assistant document (D-214), a promotion and its approval by a process owner,
#   who may put the authority each manifest asks for in force (D-41: a publication and a
#   subscription are both authority) and open what the document opens. It prints each production
#   deployment's application, id and state.
# - `action = "assistant"`, with `applications`, a list of names: the assistant document in force
#   for each in `production`, as EHOS keeps it, or nil.
# - `action = "credentials"`, with `application` and `environments`: a clerk of `run`, bound
#   `<application>.clerk` on the application in each environment, and a credential issued to it
#   for each; it prints each environment's token. A credential lives ten minutes (D-33), so a test
#   asks for one just before it calls.
# - `action = "candidate"`, with `application`, one of the maps `deploy` takes: a candidate in
#   `<application>-candidate` that carries its assistant document, deployed again when it carries
#   another, and seen active; for test/cluster/mcp_test.exs, which reaches it through the `mcp`
#   role (D-214, D-215). It prints the deployment's id, its environment and its state.
# - `action = "reader"`, with `email`, `password`, `application` and `environment`: a person
#   invited, who signs in with the invitation's link and sets the password, then is bound
#   `<application>.clerk` on the application in the environment, so that a test types the password
#   on EHOS's log-in page for an assistant's sign-in, as D-214's consent asks. It prints the
#   person's id.
# - `action = "unbind"`, with `person_id`, `application` and `environment`: the person's binding of
#   `<application>.clerk` on the application in the environment removed, as the console removes
#   one; for the test of a role binding removed while an assistant is connected (FM-20). It prints
#   how many it removed.
#
# It prints one line, `EVENTS <json>`.

alias Ehos.Accounts.Scope
alias Ehos.Applications
alias Ehos.Credentials
alias Ehos.Credentials.Keys
alias Ehos.Deployments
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

deployed = fn admin,
              production,
              %{"image" => image, "manifest" => manifest, "assistant" => assistant} ->
  candidate = candidate_carrying.(admin, manifest, image, "candidate", assistant: assistant)

  case approved.(admin, candidate, production) do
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

invited = fn admin, email ->
  case Ehos.People.invite_person(admin, email, & &1) do
    {:ok, person, {:link, token}} -> {person, token}
    {:ok, _person, other} -> raise "the invitation was delivered as #{inspect(other)}"
    {:error, reason} -> raise "the invitation was refused: #{inspect(reason)}"
  end
end

# The invitation gives a sign-in link, not an invitation's: the person signs in with it, which
# confirms them, then sets the password as their settings do.
joined = fn token, password ->
  {:ok, {person, _ended}} = Ehos.Accounts.login_person_by_magic_link(token)
  password = %{"password" => password, "password_confirmation" => password}

  case Ehos.Accounts.update_person_password(Scope.for_person(person), password) do
    {:ok, _changed} ->
      :ok

    # The fields alone: a changeset holds the password.
    {:error, %Ecto.Changeset{errors: errors}} ->
      raise "the reader's password was refused: #{inspect(Keyword.keys(errors))}"

    {:error, reason} ->
      raise "the reader's password was refused: #{inspect(reason)}"
  end
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    database_awaited.()
    admin = Scope.for_person(administrator.())

    result =
      case given.action do
        "deploy" ->
          production = served_by_shared.(admin, "production")

          Enum.map(given.applications, &deployed.(admin, production, &1))

        "assistant" ->
          production = Environments.get_environment_by_name("production")

          Map.new(given.applications, fn name ->
            application = Applications.get_application_by_name(name)

            {name, Deployments.assistant_document_in_force(application.id, production.id)}
          end)

        "candidate" ->
          %{"image" => image, "manifest" => manifest, "assistant" => assistant} =
            given.application

          deployment =
            candidate_carrying.(admin, manifest, image, "candidate", assistant: assistant)

          environment = Repo.get!(Environments.Environment, deployment.environment_id)
          %{id: deployment.id, environment: environment.name, state: deployment.state}

        "reader" ->
          application = Applications.get_application_by_name(given.application)
          environment = Environments.get_environment_by_name(given.environment)
          where = {:application, application.id, environment.id}

          # Joined first: binding a role ends the sign-in links of a person who has not joined
          # (D-47), the invitation's among them.
          {person, token} = invited.(admin, given.email)
          :ok = joined.(token, given.password)
          :ok = clerk_bound.(admin, person, application, where)
          %{person_id: person.id}

        "unbind" ->
          application = Applications.get_application_by_name(given.application)
          environment = Environments.get_environment_by_name(given.environment)
          role = "#{application.name}.clerk"

          {:ok, listed} = RoleBindings.list_bindings(admin, given.person_id)

          removed =
            for %{binding: binding} <- listed,
                binding.role == role,
                binding.application_id == application.id,
                binding.environment_id == environment.id do
              {:ok, _removed} = RoleBindings.unbind(admin, binding.id)
            end

          %{removed: length(removed)}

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
