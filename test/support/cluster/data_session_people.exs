# Run by test/cluster/data_session_test.exs in the governance pod, with `bin/ehos eval`, after a
# prelude that binds `run` (a number unique to the test run) and `count`, and after
# administrator.exs, which binds `invite` and `administrator`, once ledger is deployed to
# `production` (first_deployment.exs). The release is not started there, so this reads the signing
# keys the server reads and opens the repository itself, as Ehos.Release does.
#
# D-116 (#1606): `count` people, each bound `ehos.data_reader` on ledger in production by an
# administrator as the console binds, and one person bound nothing but what an invitation binds,
# each with a credential for EHOS's own API. It prints one line, `DATA_SESSION_PEOPLE <json>`.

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
    database_awaited.()
    admin = Scope.for_person(administrator.())
    ledger = Applications.get_application_by_name("ledger") || raise "there is no ledger"

    production =
      Environments.get_environment_by_name("production") || raise "there is no production"

    token = fn person ->
      {:ok, issued} = Credentials.issue(Scope.for_person(person), :ehos)
      issued.token
    end

    readers =
      for n <- 1..count do
        reader = invite.("data-reader-#{n}-#{run}@ledger.test")

        {:ok, _binding} =
          RoleBindings.bind(
            admin,
            reader.id,
            "ehos.data_reader",
            {:application, ledger.id, production.id},
            # D-203: in production a data role's role binding needs a reason.
            %{reason: "The cluster test of data sessions"}
          )

        token.(reader)
      end

    stranger = invite.("data-stranger-#{run}@ledger.test")
    Jason.encode!(%{readers: readers, stranger: token.(stranger)})
  end)

IO.puts("DATA_SESSION_PEOPLE " <> printed)
