---
status: proposed
date: 2026-11-20
decision-makers: []
consulted: [D-100, D-101, D-115, D-117, D-170, D-187, "docs/plans/a-database-outside-the-installation-as-a-resource.md"]
---

# D-191 · A database outside the installation that is gone for good stays in the chart's list, marked gone, and a teardown there drops nothing and records what it left

Amends: [D-101](0101-a-teardown-deletes-cluster-objects-after-it-commits-keeps-a-schema-s-name-until-its-data-is-gone-and-the-operator-drops-only-what-is-plainly-ephemeral.md),
whose schema's name is kept until its data is gone, for a database outside the installation that
its administrator marks gone; and
[D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md),
whose entry gains a field.

## Context and problem statement

An ephemeral environment bound to a database outside the installation (D-170) cannot be taken
down once that database is gone for good: decommissioned, or its cloud account deleted
([#1704](https://github.com/EmpoweredHouse/eh-os/issues/1704)). The teardown of each of its
deployments holds its finalizer until the reclaim Job and the removal Job have dropped the schema
and the roles there (`Ehos.Operator.DeploymentController.Removal.External`). A database that does
not answer gives `DatabaseUnreachable` on every pass, by design: the data may still be there, and
D-101 keeps the schema's name until it is gone. So the deployment's object stays, its resource
binding stays (`Ehos.Deployments.Teardown.settle_teardowns/2` deletes a removed environment's
binding only once no object names its schema), and the environment's name stays taken.

The administrator has no way to say that the data is gone. Taking the entry out of
`dataResources.external` is refused: the check before the upgrade
([D-187](0187-a-hook-before-the-upgrade-refuses-moving-a-bound-database-outside-the-installation-the-hourly-check-takes-back-a-former-administrator-role-s-grants-and-the-database-s-administrator-drops-kept-data.md),
`Ehos.Resources.moves/1`) counts every resource binding, the one the waiting teardown keeps
included. And if the entry did leave the list, the operator could not tell it from an instance:
its settings name only the databases outside the installation (`Ehos.Operator.Environment`), so
a deployment whose resource they do not name takes the instance's path. That path reads
CloudNativePG's objects in `ehos-data`, which the operator may read only while the chart lists an
instance, and the operator's right to delete the password Secrets there goes with the last entry
of `dataResources.external` (`data-external.yaml`). On an instance EHOS runs, none of this
happens: the instance cannot be gone while the chart lists it.

Nothing harms an installation today: the list needs the development flag until the plan's step 7.
The real runs on Cloud SQL and RDS will make and remove such databases.

## Decision drivers

1. A schema's name is not given to another binding while EHOS may still find its data there
   (D-101), unless the administrator says the database is gone.
2. A bound workload never reaches a database where its schema is not (D-170, D-187), and the
   upgrade's guards stay as they are.
3. Neither the governance plane nor the operator gains a credential or a right it does not have.
4. What a teardown leaves behind is written where the administrator reads it later, not only in a
   log or an event that goes.
5. The way out is one the administrator finds from the message the teardown waits with.

## Considered options

1. **The entry stays listed, marked gone.** An entry gains `gone: true`. The operator then checks
   nothing there, and a teardown on it drops nothing, deletes the passwords and records what it
   left in the entry's `EhosResource`. The entry leaves the list once no binding names it.
2. **The administrator takes the entry out of the list.** The check before the upgrade counts no
   binding of a removed environment, and the operator lets go of a removed deployment whose
   resource no list names.
3. **A mark the cluster's administrator puts on the object.** An annotation on the
   `EhosEnvironment` or the `EhosDeployment` that tells the operator to drop nothing there.
4. **A governed action of EHOS's.** A person with a capability asks EHOS to let one teardown go
   without its data; the console, the API and `ehosctl` get it.
5. **A documented step with `kubectl`.** The cluster's administrator removes the finalizer of each
   waiting `EhosDeployment` and deletes the two password Secrets. No code changes.
6. **The operator gives up by itself** after the database has not answered for a time.

## Decision outcome

Proposed: **the entry stays listed, marked gone**, because the chart's list is where the
administrator already says which databases exist, it keeps every guard of D-187 and every right
the operator has there, and it gives the operator a lasting place to record what it left.

**The chart.** An entry of `dataResources.external` takes `gone`, false unless given. A gone entry
is listed, registered and checked before an upgrade as any other: its `host`, `port` and
`database` cannot change while a binding names it. The chart renders it as today; the operator's
settings carry the field.

**The check.** The operator runs no check Job for a gone entry. It writes `Fit` false with the
reason `Gone`, so the governance plane refuses a deployment bound to it, as for any database that
is not fit (D-170).

**The teardown.** A deployment being removed, whose binding names a gone entry and whose data its
removal would drop, drops nothing there. The operator deletes the two password Secrets in
`ehos-data`, which it may still do, and lets its object go. Before it lets go, it adds the schema,
its four roles and the time to `left` in the entry's `EhosResource` status, where the status keeps
them while the entry is listed. It says so in a warning of the operator's log and an event too.
Then `settle_teardowns/2` deletes the binding, and the schema's name is free in EHOS.

**The way out.** The troubleshooting row of `DatabaseUnreachable` in `docs/INSTALLING.md` says:
when the database is gone for good, set `gone: true` on its entry and upgrade; once the console
shows no binding on it, take the entry out of the list. If the database answers again, before
`gone` is set back to false: take `LOGIN` from the roles in `left`, then drop them and their
schemas with D-187's statements.

### Consequences

- Good, because the administrator says what they know in the values that list the database, and
  the upgrade's own record shows it.
- Good, because D-187's guards stay whole: the entry is listed until no binding names it, and
  nothing about the database can move meanwhile.
- Good, because the operator keeps its rights in `ehos-data` and gains none, and nothing new
  reaches the governance plane or `ehosctl`.
- Good, because what was left is listed by name in the status, which the console and the API
  can show where they show the groups' members, to whoever holds `ehos.resource.manage`.
- Bad, because a database that was not gone keeps the schemas and roles in `left`, with their data,
  and nobody drops them. The schema's name is free in EHOS: if the database is listed again, under
  any name, a new environment of the same application and name takes them over with their data,
  since the roles' comments name neither the resource nor the installation. The guide says to drop
  them before `gone` goes back to false.
- Bad, because those roles keep `LOGIN` and the passwords the operator gave them, which the
  operator, every controller that reads every Secret in `ehos-data` (D-117), and whoever read
  the deleted Secrets may still know. EHOS no longer checks the database. The guide says to take
  `LOGIN` from them as soon as the database answers.
- Bad, because `left` lasts only while the entry is listed: once it leaves the list, its
  `EhosResource` goes (D-187). The guide says to keep the list before taking the entry out.
- Bad, because every teardown of a binding on a gone entry lets go at once, those of deployments
  removed from a live environment included. The administrator marks the whole database.
- Neutral: a governance plane or an operator someone has taken over gains nothing it lacks today:
  the operator owns its finalizers, and a governance plane already can delete a binding (D-115).

### Confirmation

- The chart's tests: an entry with `gone` renders, and the operator's settings carry it.
- The operator's check: a gone entry starts no check Job and reports `Gone`.
- The operator's removal: a deployment whose resource is gone lets go, deletes its password
  Secrets, drops nothing, adds the schema and roles to `left`; one whose resource is not gone waits
  as before.
- A cluster test: an ephemeral environment bound to a database outside that is stopped for good is
  taken down once its entry is marked gone, its name is free, and the entry then leaves the list.

## Pros and cons of the options

### The entry stays listed, marked gone

- Good, because it keeps the operator's settings, rights and the upgrade's guards as they are.
- Bad, because it cannot let one environment go and keep the database for another.
- Bad, because it takes two upgrades: one to mark it, one to take it out.

### The administrator takes the entry out of the list

- Good, because it is one upgrade.
- Bad, because the operator's settings cannot tell a database outside that left the list from an
  instance, and its rights in `ehos-data` go with the last entry: the teardown would still wait,
  or take the instance's path and drop nothing without a word.
- Bad, because counting no binding of a removed environment would also let the entry's `host`,
  `port` or `database` change, and a waiting teardown would then drop roles on another database.

### A mark the cluster's administrator puts on the object

- Good, because it lets one environment go and runs the rest of the removal.
- Bad, because it is an annotation that admission must keep from the governance plane, which
  writes those objects, and the reason is nowhere but the object that goes.

### A governed action of EHOS's

- Good, because it is decided and recorded in EHOS, one environment at a time.
- Bad, because it is a capability, a route and a command that let data go undropped, for a rare
  case, which D-187 declined for kept data on the same ground.

### A documented step with `kubectl`

- Good, because it needs no code.
- Bad, because a finalizer removed by hand skips the rest of the removal, and the guide asks a
  person to edit what the operator owns.

### The operator gives up by itself

- Good, because nobody has to act.
- Bad, because a database that is down for longer than the time loses its claim on the schema's
  name. No time is right for every outage.

## More information

Decided under [#1704](https://github.com/EmpoweredHouse/eh-os/issues/1704), a follow-up of the plan
[a database outside the installation as a resource](../plans/a-database-outside-the-installation-as-a-resource.md).

Revisit when a company needs EHOS to record that kept data was let go apart from the resource,
which option 4 gives.
