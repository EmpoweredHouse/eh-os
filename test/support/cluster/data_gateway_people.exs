# Run by test/cluster/data_gateway_test.exs in the governance pod, with `bin/ehos eval`, after a
# prelude that binds `run` (a number unique to the test run) and `count`, and after
# administrator.exs, which binds `invite` and `administrator`, once ledger is deployed to
# `production` (first_deployment.exs). As data_session_people.exs, it opens the repository itself.
#
# D-149 (#1623): `count` people, each bound `ehos.data_reader` on ledger in production by an
# administrator as the console binds, each with a credential for EHOS's own API and the id of
# their binding, which the test removes to see a session revoked. It prints one line,
# `DATA_GATEWAY_PEOPLE <json>`.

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

    readers =
      for n <- 1..count do
        reader = invite.("data-gateway-#{n}-#{run}@ledger.test")

        {:ok, binding} =
          RoleBindings.bind(
            admin,
            reader.id,
            "ehos.data_reader",
            {:application, ledger.id, production.id},
            # D-203: in production a data role's role binding needs a reason.
            %{reason: "The cluster test of the data gateway"}
          )

        {:ok, issued} = Credentials.issue(Scope.for_person(reader), :ehos)
        %{token: issued.token, binding: binding.id}
      end

    Jason.encode!(%{readers: readers})
  end)

IO.puts("DATA_GATEWAY_PEOPLE " <> printed)
