# Run by test/cluster/closing_test.exs in the governance pod, with `bin/ehos eval`, after a prelude
# that binds `manifest` (the JSON of test/support/fixtures/manifests/ledger.json) and `run` (a
# number unique to the test run). The release is not started there, so this reads the signing keys
# the server reads and opens the repository itself, as Ehos.Release does.
#
# It goes through the functions the console calls, so every step is decided and recorded as it is
# there: the environment `staging`, the manifest submitted and put in force there by an
# administrator, a clerk bound `ledger.clerk` and an auditor bound `ledger.auditor`, and a
# credential issued to each for `ledger/staging`, and one refused to a person bound to nothing
# there. It prints one line, `CREDENTIALS <json>`.

import Ecto.Query

alias Ehos.Accounts
alias Ehos.Accounts.{Person, Scope}
alias Ehos.Applications
alias Ehos.Authority.RoleBinding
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

# Invited as the release command invites, so every invitation is recorded, but without printing
# the one-time sign-in link it prints: this script's output can reach CI's log.
invite = fn email ->
  {:ok, discarded} = StringIO.open("")
  leader = Process.group_leader()
  Process.group_leader(self(), discarded)

  try do
    :ok = Release.print_invitation(email)
  after
    Process.group_leader(self(), leader)
    StringIO.close(discarded)
  end

  Accounts.get_person_by_email(email)
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    environment =
      Environments.get_environment_by_name("staging") ||
        (
          :ok = Release.print_environment("staging", "ephemeral")
          Environments.get_environment_by_name("staging")
        )

    # The platform's administrator: an enabled one, if the cluster has any administrator, or, in a
    # new cluster, the first person invited, who becomes it (D-37). A developer's own cluster may
    # already have one, and this then acts, and is recorded, as that person.
    administrators =
      Repo.all(
        from p in Person,
          join: b in RoleBinding,
          on: b.principal_id == p.id,
          where: b.role == "ehos.administrator" and is_nil(b.application_id)
      )

    administrator =
      case {Enum.find(administrators, &is_nil(&1.disabled_at)), administrators} do
        {%Person{} = enabled, _all} -> enabled
        {nil, []} -> invite.("administrator@ledger.test")
        {nil, _disabled} -> raise "every administrator of this cluster's EHOS is disabled"
      end

    admin = Scope.for_person(administrator)

    {:ok, version, _created_or_known} = Applications.submit_manifest(admin, manifest)
    {:ok, _in_force} = Applications.activate(admin, version, environment)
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
