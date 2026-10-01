# Run by test/cluster/first_deployment_test.exs in the governance pod, with `bin/ehos eval`, after a
# prelude that binds `manifest` (an `ehos.manifest/v2`), `image` (pinned by digest) and `run` (a
# number unique to the test run), and after administrator.exs, which binds `invite` and
# `administrator`. The release is not started there, so this reads the signing keys the server
# reads and opens the repository itself, as Ehos.Release does.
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
alias Ehos.Environments
alias Ehos.Repo
alias Ehos.Resources
alias Ehos.RoleBindings

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, keys} = Keys.load(System.fetch_env!("SIGNING_KEYS_DIR"))
:ok = Keys.put(keys)

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    admin = Scope.for_person(administrator.())

    resource =
      case Resources.get_resource_by_name("shared") do
        %{serves: nil} = unclassified ->
          {:ok, classified} = Resources.classify(admin, unclassified, :production)
          classified

        %{serves: :production} = classified ->
          classified

        nil ->
          raise "the chart registered no resource shared"

        other ->
          raise "the resource shared serves #{other.serves}, not production, and a class is set once"
      end

    environment =
      case Environments.get_environment_by_name("production") do
        nil ->
          {:ok, created} = Environments.create(admin, %{name: "production", type: "production"})
          created

        %{type: :production} = existing ->
          existing

        other ->
          raise "the environment production is #{other.type}, not production"
      end

    # ledger's schema goes on shared: as the environment's default, and with no binding of its own
    # there to another instance.
    bindings = for b <- Resources.bindings(environment), b.kind == resource.kind, do: b

    case Enum.find(bindings, &is_nil(&1.application_id)) do
      nil -> {:ok, _bound} = Resources.bind_default(admin, environment, resource)
      %{resource_id: id} when id == resource.id -> :ok
      other -> raise "production's default #{other.kind} is #{other.resource.name}, not shared"
    end

    for %{application: %{name: "ledger"}, resource: %{name: name}} <- bindings,
        name != "shared",
        do: raise("ledger has a binding of its own in production, to #{name}")

    deployment =
      case Deployments.deploy(admin, environment, image, manifest) do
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
