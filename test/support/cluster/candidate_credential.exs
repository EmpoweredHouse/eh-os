# Run by `mix ehos.cluster candidate` (Ehos.Dev.Candidate) in the governance pod, with
# `bin/ehos eval`, after administrator.exs and environment.exs. The release is not started there,
# so this reads the signing keys the server reads and opens the repository itself, as
# Ehos.Release does.
#
# D-EI: a credential of the platform's administrator for EHOS's own API, with which the command
# deploys a candidate as `ehosctl deploy` would. It prints one line, `CANDIDATE_CREDENTIAL <json>`,
# which the command reads and prints nowhere.

alias Ehos.Accounts.Scope
alias Ehos.Credentials
alias Ehos.Credentials.Keys
alias Ehos.Repo

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, keys} = Keys.load(System.fetch_env!("SIGNING_KEYS_DIR"))
:ok = Keys.put(keys)

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    {:ok, issued} = Credentials.issue(Scope.for_person(administrator.()), :ehos)
    Jason.encode!(%{token: issued.token})
  end)

IO.puts("CANDIDATE_CREDENTIAL " <> printed)
