# Run by test/cluster/landscape_test.exs in the governance pod, with `bin/ehos eval`, after a
# prelude that binds `action` and what it needs, administrator.exs and environment.exs. What the
# prelude binds is read from `binding()`, since this file is compiled whole and each action binds
# only its own. The release is not started there: it reads the signing keys the server reads,
# starts Ehos.PubSub, which a binding and a decision broadcast on, and opens the repository
# itself, as Ehos.Release does. It prints one line, `LANDSCAPE <json>`.
#
# Everything goes through the functions the console calls, so each is decided and recorded as it
# is there:
#
# - `"setup"`, with `run` (a string unique to the test run), `environment` and `manifests`: the
#   environment, ephemeral and of no application, served by `trial` (environment.exs), since an
#   application's own ephemeral environment holds that application alone and production is
#   reached only by promotion (D-105); each manifest registered, as `ehosctl apps register` does;
#   a deployer, who holds `ehos.platform_operator` and `ehos.application_administrator` on the
#   platform; and a reader, who holds `ehos.registrar` on the last application in that environment
#   alone, which lets them read its landscape and see that application and no other (#791). Each
#   person sets a password. Prints both, with their passwords, which the test never prints.
# - `"credential"`, with `person_id`: a credential for EHOS's API issued to that person, as
#   `ehosctl login` is issued one. Prints it, which the test never prints.
# - `"kept"`, with `environment` and `person_id`: what EHOS keeps that a refused deployment could
#   have left: each application's deployments in the environment, how many graph documents EHOS
#   keeps in all, and every refused `deployment.deploy` recorded for that person, oldest first.

alias Ehos.Accounts
alias Ehos.Accounts.Scope
alias Ehos.Applications
alias Ehos.Applications.Application, as: App
alias Ehos.Audit.Event
alias Ehos.Credentials
alias Ehos.Credentials.Keys
alias Ehos.Deployments.Deployment
alias Ehos.Environments.Environment
alias Ehos.Landscape.GraphDocument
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
    database_awaited.()
    admin = Scope.for_person(administrator.())

    bind = fn person, role, where ->
      case RoleBindings.bind(admin, person.id, role, where) do
        {:ok, _binding} -> :ok
        {:error, reason} -> raise "#{role} was not bound: #{inspect(reason)}"
      end
    end

    person = fn name ->
      person = invite.("#{name}-#{given.run}@landscape.test")
      # Well past the 12 characters a password needs, and nothing a form encoding mangles.
      password = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

      case Accounts.update_person_password(Scope.for_person(person), %{
             "password" => password,
             "password_confirmation" => password
           }) do
        {:ok, _changed} -> {person, password}
        {:error, _refused} -> raise "#{name}'s password was not set"
      end
    end

    submitted = fn manifest ->
      case Applications.submit_manifest(admin, manifest) do
        {:ok, version, _changes} -> Repo.get!(App, version.application_id)
        {:error, reason} -> raise "the manifest was refused: #{inspect(reason)}"
      end
    end

    issued = fn person ->
      case Credentials.issue(Scope.for_person(person), :ehos) do
        {:ok, issued} -> %{token: issued.token}
        {:error, reason} -> raise "no credential was issued: #{inspect(reason)}"
      end
    end

    result =
      case given.action do
        "setup" ->
          environment = served_by_trial.(admin, given.environment)

          applications = for manifest <- given.manifests, do: submitted.(manifest)

          {deployer, deployer_password} = person.("deployer")
          bind.(deployer, "ehos.platform_operator", :platform)
          bind.(deployer, "ehos.application_administrator", :platform)

          {reader, reader_password} = person.("reader")

          bind.(
            reader,
            "ehos.registrar",
            {:application, List.last(applications).id, environment.id}
          )

          %{
            deployer: %{id: deployer.id, email: deployer.email, password: deployer_password},
            reader: %{id: reader.id, email: reader.email, password: reader_password}
          }

        "credential" ->
          person = Repo.get!(Accounts.Person, given.person_id)

          issued.(person)

        "kept" ->
          environment = Repo.get_by!(Environment, name: given.environment)

          deployments =
            Repo.all(
              from d in Deployment,
                join: a in App,
                on: a.id == d.application_id,
                where: d.environment_id == ^environment.id,
                group_by: a.name,
                select: {a.name, count(d.id)}
            )

          refused =
            Repo.all(
              from e in Event,
                where:
                  e.actor_id == ^given.person_id and e.action == "deployment.deploy" and
                    e.outcome == :refused,
                order_by: [asc: e.occurred_at],
                select: map(e, [:action, :capability, :outcome, :reason, :details])
            )

          %{
            deployments: Map.new(deployments),
            graph_documents: Repo.aggregate(GraphDocument, :count),
            refused: refused
          }
      end

    Jason.encode!(result)
  end)

IO.puts("LANDSCAPE " <> printed)
