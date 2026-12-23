# Read before a script the cluster tests run in the governance pod with `bin/ehos eval`
# (test/support/cluster/first_deployment.exs, deployments.exs). It binds three
# functions, which need the repository the script opens:
#
# - `database_awaited.()` waits, for up to a minute and a half, until the database answers, as
#   `bin/migrate` waits. A script calls it first: the pool it opens is new, and refuses a query that
#   no connection serves in about 4 seconds, as happens on a busy node (#2715);
# - `invite.(email)` invites a person as the release command invites, so every invitation is
#   recorded, but without printing the one-time sign-in link it prints: a script's output can
#   reach CI's log;
# - `administrator.()` is the platform's administrator: an enabled one, if the cluster has any
#   administrator, or, in a new cluster, the first person invited, who becomes it (D-37). A
#   developer's own cluster may already have one, and the script then acts, and is recorded, as
#   that person.

database_awaited = fn ->
  :ok =
    Ehos.Release.await(fn -> Ehos.HealthImpl.check("SELECT 1", 1_000, Ehos.Repo) end, 30, 2_000)
end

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
