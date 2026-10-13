# Run by test/cluster/telemetry_test.exs in the governance pod, with `bin/ehos eval`, after a
# prelude that binds `run` (a number unique to the test run) and after administrator.exs, which
# binds `invite` and `administrator`, once ledger is deployed to `production`
# (first_deployment.exs). The release is not started there, so this reads the signing keys the
# server reads and opens the repository itself, as Ehos.Release does.
#
# #464: a person bound `ehos.application_administrator` on ledger in production, by an
# administrator as the console binds, and their credential for EHOS's own API. It prints one
# line, `TELEMETRY_READER <json>`.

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

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    admin = Scope.for_person(administrator.())
    ledger = Applications.get_application_by_name("ledger")
    production = Environments.get_environment_by_name("production")
    reader = invite.("reader-#{run}@ledger.test")

    {:ok, _binding} =
      RoleBindings.bind(
        admin,
        reader.id,
        "ehos.application_administrator",
        {:application, ledger.id, production.id}
      )

    {:ok, issued} = Credentials.issue(Scope.for_person(reader), :ehos)
    Jason.encode!(%{token: issued.token})
  end)

IO.puts("TELEMETRY_READER " <> printed)
