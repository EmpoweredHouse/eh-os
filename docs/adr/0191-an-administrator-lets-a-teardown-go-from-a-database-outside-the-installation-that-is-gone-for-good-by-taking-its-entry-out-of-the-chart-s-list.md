---
status: proposed
date: 2026-11-20
decision-makers: []
consulted: [D-100, D-101, D-170, D-187, "docs/plans/a-database-outside-the-installation-as-a-resource.md"]
---

# D-191 · An administrator lets a teardown go from a database outside the installation that is gone for good by taking its entry out of the chart's list, which a binding of a removed environment no longer holds

Amends: [D-187](0187-a-hook-before-the-upgrade-refuses-moving-a-bound-database-outside-the-installation-the-hourly-check-takes-back-a-former-administrator-role-s-grants-and-the-database-s-administrator-drops-kept-data.md),
whose check before an upgrade counts every resource binding; and
[D-101](0101-a-teardown-deletes-cluster-objects-after-it-commits-keeps-a-schema-s-name-until-its-data-is-gone-and-the-operator-drops-only-what-is-plainly-ephemeral.md),
whose schema's name is kept until its data is gone, for a database outside the installation that
its administrator says is gone.

## Context and problem statement

An ephemeral environment bound to a database outside the installation
([D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md))
cannot be taken down once that database is gone for good: decommissioned, or its cloud account
deleted ([#1704](https://github.com/EmpoweredHouse/eh-os/issues/1704)). The teardown of each of
its deployments holds its finalizer until the reclaim Job and the removal Job have dropped the
schema and the roles there (`Ehos.Operator.DeploymentController.Removal.External`). A database that
does not answer gives `DatabaseUnreachable` on every pass, by design: the data may still be there,
and [D-101](0101-a-teardown-deletes-cluster-objects-after-it-commits-keeps-a-schema-s-name-until-its-data-is-gone-and-the-operator-drops-only-what-is-plainly-ephemeral.md)
keeps the schema's name until it is gone. So the deployment's object stays, its resource binding
stays (`Ehos.Deployments.Teardown.settle_teardowns/2` deletes a removed environment's binding only
once no object names its schema), and the environment's name stays taken.

The administrator cannot say that the data is gone either. Taking the entry out of
`dataResources.external` is refused: the check before the upgrade
([D-187](0187-a-hook-before-the-upgrade-refuses-moving-a-bound-database-outside-the-installation-the-hourly-check-takes-back-a-former-administrator-role-s-grants-and-the-database-s-administrator-drops-kept-data.md),
`Ehos.Resources.moves/1`) counts every resource binding, the one the waiting teardown keeps
included, and the release task refuses the same list. On an instance EHOS runs this cannot happen:
the instance cannot be gone while the chart lists it.

Nothing harms an installation today: the list needs the development flag until the plan's step 7.
The real runs on Cloud SQL and RDS will make and remove such databases.

## Decision drivers

1. A schema's name is not given to another binding while EHOS may still find its data there
   (D-101), unless a person who knows says the data is gone.
2. A bound workload never reaches a database where its schema is not (D-170, D-187).
3. Neither the governance plane nor the operator gains a credential or a right it does not have.
4. The way out is one the administrator finds from the message the teardown waits with.
5. What EHOS lets go of without dropping it, it says, where the administrator reads it.

## Considered options

1. **The administrator takes the entry out of the chart's list.** The check before the upgrade and
   the release task count no binding of an environment that is removed. The operator lets a
   removed deployment go without its data when the chart lists its resource no more, and says so.
2. **A governed action of EHOS's.** A person with a capability asks EHOS to let one teardown go
   without its data; the console, the API and `ehosctl` get it.
3. **A documented step with `kubectl`.** The cluster's administrator removes the finalizer of each
   waiting `EhosDeployment` and deletes the two password Secrets in `ehos-data`. No code changes.
4. **The operator gives up by itself** after the database has not answered for a time, such as 7
   days.

## Decision outcome

Proposed: **the administrator takes the entry out of the chart's list**, because the list is where
the administrator already says which databases exist, it needs no capability, route or command, and
it holds every guard of D-187 for a binding that a live environment holds.

**The upgrade.** `Ehos.Resources.moves/1`, which the check before the upgrade and the release task
run, counts only the resource bindings of an environment that is not removed. A binding of a
removed environment is kept only so that its schema's name stays taken while its teardown runs;
its environment's workloads are stopped before its data is dropped (D-100). An entry whose
bindings are all of removed environments may then leave the list.

**The teardown.** A deployment being removed whose binding names a resource that the operator's
settings list neither as an instance nor as a database outside the installation drops nothing
there, deletes the two password Secrets in `ehos-data`, and lets its object go. It says so in a
warning of the operator's log and in an event on the object: the data on that database, if there is
any, is not dropped and is the database's administrator's. A resource that the settings list as
an instance stays as it is now.

**The guide.** The troubleshooting row of `DatabaseUnreachable` in `docs/INSTALLING.md` says: when
the database is gone for good, take its entry out of the list and upgrade; when it may come back,
drop what the teardown left with the statements of D-187 once it answers, before it is listed again.

### Consequences

- Good, because the way out is the administrator's own statement that the database is gone, in the
  values that list it, and the upgrade's own record shows it.
- Good, because nothing new reaches the governance plane, the operator or `ehosctl`.
- Good, because a binding of a live environment still holds the entry, so a bound workload keeps
  its way to its data.
- Bad, because a database that was not gone keeps the schema and the roles, which nobody drops,
  and the schema's name is free in EHOS. If the entry is listed again, a new environment of the same
  name and application takes them over, with their data: the provisioning Job finds roles it marked
  for that application and environment. The guide says to drop them before the database is listed
  again.
- Bad, because the teardowns of every removed environment bound to the entry let go at once,
  those whose database only does not answer now included. The administrator takes the entry away
  for all of them.
- Bad, because it rests on `removed_at` of the environment, which the governance plane writes: a
  governance plane someone has taken over can mark a live environment removed and so let an
  upgrade take its database away. It can already delete the binding (D-115).
- Neutral: the release task and the check before the upgrade keep one rule, as D-187 requires.

### Confirmation

- `Ehos.Resources.moves/1`: a resource bound only in a removed environment may leave the list; one
  bound in a live environment is refused.
- The operator's removal: a deployment whose resource the settings no longer list lets go, deletes
  its password Secrets, drops nothing and says so; one whose resource is listed waits as before.
- A cluster test: an ephemeral environment bound to a database outside that is stopped for good is
  taken down after its entry leaves the list, and its name is free.

## Pros and cons of the options

### The administrator takes the entry out of the chart's list

- Good, because it says what the administrator knows, where the database is listed.
- Bad, because it cannot let one environment go and keep the entry for another.

### A governed action of EHOS's

- Good, because it is decided and recorded in EHOS, one environment at a time.
- Bad, because it is a capability, a route and a command that let data go undropped, for a rare
  case, which D-187 declined for kept data on the same ground.

### A documented step with `kubectl`

- Good, because it needs no code.
- Bad, because a finalizer removed by hand skips the rest of the removal, its network rules and
  objects in the environment's namespace included, and the guide asks a person to edit what the
  operator owns.

### The operator gives up by itself

- Good, because nobody has to act.
- Bad, because a database that is down for longer than the time loses its claim on the schema's
  name, and its data is taken by the next environment of that name. No time is right for every
  outage.

## More information

Decided under [#1704](https://github.com/EmpoweredHouse/eh-os/issues/1704), a follow-up of the plan
[a database outside the installation as a resource](../plans/a-database-outside-the-installation-as-a-resource.md).

Revisit when a company needs EHOS to record that kept data was let go, which option 2 gives.
