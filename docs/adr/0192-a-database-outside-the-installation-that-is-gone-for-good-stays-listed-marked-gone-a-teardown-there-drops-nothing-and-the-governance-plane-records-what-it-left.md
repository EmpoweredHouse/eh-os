---
status: accepted
date: 2026-11-20
decision-makers: [Emil]
consulted: [D-100, D-101, D-115, D-117, D-170, D-187, "docs/plans/a-database-outside-the-installation-as-a-resource.md"]
---

# D-192 · A database outside the installation that is gone for good stays in the chart's list, marked gone, a teardown there drops nothing, and the governance plane records what it left

*Amended on 26 November 2026 ([#1820](https://github.com/EmpoweredHouse/eh-os/issues/1820)):* the
chart gives the operator its Role in `ehos-data` whatever it lists, so the operator may read
CloudNativePG's objects there, and create and delete the roles' password Secrets, also with no
instance and no database outside listed. The outcome holds: for an entry that left the list, the
instance's path stops before it writes anything, as the instance is not there.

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
of `dataResources.external` when no instance is listed (`data-external.yaml`, `data.yaml`). On an instance EHOS runs, none of this
happens: the instance cannot be gone while the chart lists it.

Nothing harms an installation today: the list needs the development flag until the plan's step 7.
The real runs on Cloud SQL and RDS will make and remove such databases.

## Decision drivers

1. A schema's name is not given to another binding while EHOS may still find its data there
   (D-101), unless the administrator says the database is gone.
2. A bound workload never reaches a database where its schema is not (D-170, D-187), and the
   upgrade's guards stay as they are.
3. Neither the governance plane nor the operator gains a credential or a right it does not have.
4. What a teardown leaves behind is written where the administrator reads it later, by a part that
   knows the binding, not only in a log or an event that goes, and not in an object an upgrade
   replaces.
5. The way out is one the administrator finds from the message the teardown waits with.

## Considered options

1. **The entry stays listed, marked gone.** An entry gains `gone: true`, which the upgrade refuses
   while a live environment is bound to it. The operator then checks nothing there, and a teardown
   on it drops nothing and deletes the passwords; the governance plane records what was left when
   it deletes the binding. The entry leaves the list once no binding names it.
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

Chosen: **the entry stays listed, marked gone**, because the chart's list is where the
administrator already says which databases exist, it keeps every guard of D-187 and every right
the operator has there, and the governance plane, which holds the bindings, records what was left
in the audit record that lasts.

**The chart.** An entry of `dataResources.external` takes `gone`, false unless given. A gone entry
is listed, registered and checked before an upgrade as any other: its `host`, `port` and
`database` cannot change while a binding names it. The chart renders it as today; the operator's
settings carry the field. The check before the upgrade and the release task also refuse `gone:
true` on an entry that a binding of an environment that is not removed names: a production
environment bound there is removed or unbound first, and its data is kept, as D-100 keeps it. So
marking a live database gone by mistake is refused before anything changes. As for a move
(D-187), a binding made while the upgrade runs, after the check read the bindings, is refused only
by the release task, after Helm changed the release; the governance plane then refuses its
deployments, since the entry is not fit. `ehosctl`, which
reads the entries back at each install and upgrade, keeps the field, in the same piece of work.

**The check.** The operator runs no check Job for a gone entry. It writes `Fit` false with the
reason `Gone`, so the governance plane refuses a deployment bound to it, as for any database that
is not fit (D-170).

**The teardown.** A deployment being removed, whose binding names a gone entry and whose data its
removal would drop, drops nothing there. The operator's settings say the entry is gone; it lets
the object go only once the entry's `EhosResource` also reports `Gone`, so the governance plane,
which reads that status and not the settings, can see it. The operator deletes the two password
Secrets in `ehos-data`, which it may still do, lets its object go, and says so in a warning of its
log and an event. Then `settle_teardowns/2` deletes the binding, and the schema's name is free in
EHOS. When it deletes a binding whose resource's `EhosResource` reports `Gone`, the governance
plane records an audit event that names the resource, the schema and its four roles, from its own
binding: the operator's status only says the entry is gone, and names nothing. An upgrade that
writes the object again between the two empties its status until the operator's next pass; a
binding deleted in that moment gets no audit event. What was left is still in the audit record:
the environment's removal or its expiry (`environment.remove`, `environment.expire`) names its
schemas, and the four roles are named
after the schema (`<schema>_owner`, `_app`, `_read`, `_write`), so the guide reads both.

**The way out.** The troubleshooting row of `DatabaseUnreachable` in `docs/INSTALLING.md` says:
when the database is gone for good, set `gone: true` on its entry and upgrade; once the console
shows no binding on it, take the entry out of the list. If the database answers again, before
`gone` is set back to false: take `LOGIN` from the roles that the audit events name, those of each removed environment's schemas included, then drop
them and their schemas with D-187's statements.

### Consequences

- Good, because the administrator says what they know in the values that list the database, and
  the upgrade's own record shows it.
- Good, because D-187's guards stay whole: the entry is listed until no binding names it, and
  nothing about the database can move meanwhile.
- Good, because the operator keeps its rights in `ehos-data` and gains none, and nothing new
  reaches the governance plane or `ehosctl`.
- Good, because what was left is named in the audit record, from the governance plane's own
  binding; where an upgrade made it miss one, the environment's removal or expiry names the schema.
- Bad, because a database that was not gone keeps the schemas and roles that the audit events name, with their data,
  and nobody drops them. The schema's name is free in EHOS: if the database is listed again, under
  any name, a new environment of the same application and name takes them over with their data,
  since the roles' comments name neither the resource nor the installation. The guide says to drop
  them before `gone` goes back to false; `ehosctl` keeping the field means no routine upgrade sets
  it back.
- Bad, because those roles keep `LOGIN` and the passwords the operator gave them, which the
  operator, every controller that reads every Secret in `ehos-data` (D-117), and whoever read
  the deleted Secrets may still know. EHOS no longer checks the database. The guide says to take
  `LOGIN` from them as soon as the database answers.
- Bad, because the administrator reads the audit record to know what to drop, and a governance
  plane someone has taken over writes that record (D-115). It could name a live binding's schema;
  the guide says to drop only what the console shows bound to no environment.
- Bad, because a production environment bound to the database is removed or unbound before the
  entry can be marked gone. Its data there is kept, as on any removal of production.
- Bad, because while the entry is gone, no check runs on the database, so D-187's take-back of a
  former `administratorRole`'s grants stops too. With no live environment bound, nothing of EHOS's
  runs there.
- Neutral: a governance plane or an operator someone has taken over gains nothing it lacks today:
  the operator owns its finalizers, and a governance plane already can delete a binding (D-115).

### Confirmation

- The chart's tests: an entry with `gone` renders, and the operator's settings carry it.
- `Ehos.Resources.moves/1`, or its neighbour: `gone: true` on an entry a live environment's binding
  names is refused; on one that only removed environments' bindings name, it is taken.
- `ehosctl`'s read-back keeps `gone`.
- The operator's check: a gone entry starts no check Job and reports `Gone`.
- The operator's removal: a deployment whose resource is gone lets go, deletes its password
  Secrets and drops nothing; one whose resource is not gone waits as before.
- The governance plane: deleting a binding on a gone resource records the schema and its four
  roles, and an upgrade does not lose it.
- A cluster test: an ephemeral environment bound to a database outside that is stopped for good is
  taken down once its entry is marked gone, its name is free, and the entry then leaves the list.

## Pros and cons of the options

### The entry stays listed, marked gone

- Good, because it keeps the operator's settings, rights and the upgrade's guards as they are, and
  the record of what was left is the governance plane's, which knows the bindings.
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
