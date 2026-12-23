# Run by test/cluster/first_deployment_test.exs in the governance pod, with `bin/ehos eval`, after a
# prelude that binds `manifest` (an `ehos.manifest/v2`), `image` (pinned by digest) and `run` (a
# number unique to the test run), and after administrator.exs, which binds `invite` and
# `administrator`, and environment.exs, which binds `served_by_shared`. The release is not started
# there, so this reads the signing keys the server reads, starts Ehos.PubSub, which a decision
# broadcasts its moves on, and opens the repository itself, as Ehos.Release does.
#
# It goes through the functions the console calls, as an administrator, so every step is decided
# and recorded as it is there:
#
# - the chart's PostgreSQL instance `shared` classified to serve production (D-57), unless it is
#   already; an instance classified otherwise stops the script, since a class is set once;
# - the environment `production`, of that type, with `shared` as its default database, and no
#   binding of ledger's own there to another instance;
# - the image deployed there with the manifest (`Ehos.Deployments.deploy/5`), which binds its
#   database and writes its objects;
# - a clerk bound `ledger.clerk` and an auditor bound `ledger.auditor` there, and a credential
#   issued to each for `ledger/production`.
#
# What a cluster has already, from an earlier run, is used again. It prints one line,
# `FIRST_DEPLOYMENT <json>`.

alias Ehos.Accounts.Scope
alias Ehos.Credentials
alias Ehos.Credentials.Keys
alias Ehos.Deployments
alias Ehos.Repo
alias Ehos.RoleBindings

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, keys} = Keys.load(System.fetch_env!("SIGNING_KEYS_DIR"))
:ok = Keys.put(keys)
# The release is not started here: the decision broadcasts its moves on Ehos.PubSub (D-65).
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    database_awaited.()
    admin = Scope.for_person(administrator.())

    environment = served_by_shared.(admin, "production")

    deployment =
      case promoted.(admin, environment, image, manifest) do
        {:ok, deployment} -> deployment
        {:error, reason} -> raise "the deployment was refused: #{inspect(reason)}"
      end

    where = {:application, deployment.application_id, environment.id}

    credential = fn actor ->
      person = invite.("#{actor}-#{run}@ehos-ledger.test")
      {:ok, _binding} = RoleBindings.bind(admin, person.id, "ledger.#{actor}", where)
      {:ok, issued} = Credentials.issue(Scope.for_person(person), where)
      %{subject: person.id, token: issued.token, capabilities: issued.capabilities}
    end

    Jason.encode!(%{
      deployment:
        Map.take(deployment, [
          :id,
          :state,
          :image,
          :image_digest,
          :manifest_digest,
          :authority_digest,
          :object
        ]),
      clerk: credential.(:clerk),
      auditor: credential.(:auditor)
    })
  end)

IO.puts("FIRST_DEPLOYMENT " <> printed)
