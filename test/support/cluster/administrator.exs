# Read before a script the cluster tests run in the governance pod with `bin/ehos eval`
# (test/support/cluster/ledger_credentials.exs, first_deployment.exs, deployments.exs). It binds two
# functions, which need the repository the script opens:
#
# - `invite.(email)` invites a person as the release command invites, so every invitation is
#   recorded, but without printing the one-time sign-in link it prints: a script's output can
#   reach CI's log;
# - `administrator.()` is the platform's administrator: an enabled one, if the cluster has any
#   administrator, or, in a new cluster, the first person invited, who becomes it (D-37). A
#   developer's own cluster may already have one, and the script then acts, and is recorded, as
#   that person.

invite = fn email ->
  {:ok, discarded} = StringIO.open("")
  leader = Process.group_leader()
  Process.group_leader(self(), discarded)

  try do
    :ok = Ehos.Release.print_invitation(email)
  after
    Process.group_leader(self(), leader)
    StringIO.close(discarded)
  end

  Ehos.Accounts.get_person_by_email(email)
end

administrator = fn ->
  import Ecto.Query

  administrators =
    Ehos.Repo.all(
      from p in Ehos.Accounts.Person,
        join: b in Ehos.Authority.RoleBinding,
        on: b.principal_id == p.id,
        where: b.role == "ehos.administrator" and is_nil(b.application_id)
    )

  case {Enum.find(administrators, &is_nil(&1.disabled_at)), administrators} do
    {%Ehos.Accounts.Person{} = enabled, _all} -> enabled
    {nil, []} -> invite.("administrator@ledger.test")
    {nil, _disabled} -> raise "every administrator of this cluster's EHOS is disabled"
  end
end
