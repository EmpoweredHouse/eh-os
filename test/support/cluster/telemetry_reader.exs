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

# What the prelude may bind besides `run`: `environment`, ledger's environment to bind the reader
# in (`production` unless given), and `role` (`ehos.application_administrator` unless given);
# `ehos.platform_operator` is bound at the whole platform (D-102, #495).
given = Map.new(binding())
role = Map.get(given, :role, "ehos.application_administrator")

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    admin = Scope.for_person(administrator.())
    ledger = Applications.get_application_by_name("ledger")
    name = Map.get(given, :environment, "production")

    production =
      Environments.get_environment_by_name(name) || raise "there is no environment #{name}"

    reader = invite.("reader-#{run}@ledger.test")

    scope =
      if role == "ehos.platform_operator",
        do: :platform,
        else: {:application, ledger.id, production.id}

    {:ok, _binding} = RoleBindings.bind(admin, reader.id, role, scope)

    # D-131: EHOS's API is for someone let in, as an invitation lets them in.
    Ehos.Authority.bind_member(reader)
    {:ok, issued} = Credentials.issue(Scope.for_person(reader), :ehos)
    Jason.encode!(%{token: issued.token, email: reader.email})
  end)

IO.puts("TELEMETRY_READER " <> printed)
