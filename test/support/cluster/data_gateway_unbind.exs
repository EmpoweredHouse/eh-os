# Run by test/cluster/data_gateway_test.exs in the governance pod, with `bin/ehos eval`, after a
# prelude that binds `binding`, and after administrator.exs, which binds `administrator`. It removes
# that role binding as an administrator removes one on the console, and prints one line,
# `DATA_GATEWAY_UNBOUND <json>`: what the gateway's next check does with the person's session is the
# test's (D-116, D-149).

alias Ehos.Accounts.Scope
alias Ehos.Credentials.Keys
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
    {:ok, _removed} = RoleBindings.unbind(admin, binding)
    Jason.encode!(%{unbound: binding})
  end)

IO.puts("DATA_GATEWAY_UNBOUND " <> printed)
