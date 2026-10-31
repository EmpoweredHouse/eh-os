# Run by test/cluster/closing_test.exs in the governance pod, with `bin/ehos eval`, after a prelude
# that binds `manifest` (the JSON of test/support/fixtures/manifests/ledger.json) and `run` (a
# number unique to the test run), and after administrator.exs, which binds `invite` and
# `administrator`, and environment.exs, whose `kept` it uses. The release is not started there, so this reads the signing keys the server
# reads and opens the repository itself, as Ehos.Release does.
#
# It goes through the functions the console calls, so every step is decided and recorded as it is
# there: the environment `staging`, the manifest submitted there by an administrator, a clerk bound
# `ledger.clerk` and an auditor bound `ledger.auditor`, and a credential issued to each for
# `ledger/staging`, and one refused to a person bound to nothing there. The manifest is put in
# force with the function a deployment calls (D-154): ledger runs there, applied with `kubectl`,
# and no deployment of EHOS's puts it there. It prints one line, `CREDENTIALS <json>`.

import Ecto.Query

alias Ehos.Accounts
alias Ehos.Accounts.Scope
alias Ehos.Applications
alias Ehos.Credentials
alias Ehos.Credentials.Keys
alias Ehos.Environments
alias Ehos.Release
alias Ehos.Repo
alias Ehos.RoleBindings

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, keys} = Keys.load(System.fetch_env!("SIGNING_KEYS_DIR"))
:ok = Keys.put(keys)

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    environment =
      case Environments.get_environment_by_name("staging") do
        nil ->
          :ok = Release.print_environment("staging", "ephemeral")
          Environments.get_environment_by_name("staging")

        existing ->
          kept.(existing)
      end

    admin = Scope.for_person(administrator.())

    {:ok, version, _created_or_known} = Applications.submit_manifest(admin, manifest)

    {:ok, {:ok, _details}} =
      Repo.transaction(fn -> Applications.put_version_in_force(admin, version, environment) end)

    where = {:application, version.application_id, environment.id}

    credential = fn actor ->
      person = invite.("#{actor}-#{run}@ledger.test")
      {:ok, _binding} = RoleBindings.bind(admin, person.id, "ledger.#{actor}", where)
      {:ok, issued} = Credentials.issue(Scope.for_person(person), where)
      %{subject: person.id, token: issued.token, capabilities: issued.capabilities}
    end

    # FM-16: someone no role of ledger is bound to in staging is refused a credential for it, and
    # the refusal is in EHOS's audit record.
    stranger = invite.("stranger-#{run}@ledger.test")
    {:error, refused} = Credentials.issue(Scope.for_person(stranger), where)

    recorded =
      Repo.exists?(
        from e in Ehos.Audit.Event,
          where: e.action == "credential.issue" and e.outcome == :refused,
          where: e.subject_id == ^stranger.id and e.reason == ^Atom.to_string(refused)
      )

    clerk = credential.(:clerk)

    # The clerk's credential for EHOS's own API: signed by the same key, for another audience.
    {:ok, for_ehos} =
      Credentials.issue(Scope.for_person(Accounts.get_person!(clerk.subject)), :ehos)

    Jason.encode!(%{
      clerk: Map.put(clerk, :ehos_token, for_ehos.token),
      auditor: credential.(:auditor),
      stranger: %{refused: refused, recorded: recorded}
    })
  end)

IO.puts("CREDENTIALS " <> printed)
