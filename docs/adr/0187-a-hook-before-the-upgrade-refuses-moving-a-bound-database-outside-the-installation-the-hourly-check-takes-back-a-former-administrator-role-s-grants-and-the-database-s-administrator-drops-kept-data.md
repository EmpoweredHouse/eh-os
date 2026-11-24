---
status: accepted
date: 2026-11-17
decision-makers: [Emil]
consulted: [D-54, D-55, D-60, D-100, D-101, D-170, "docs/plans/a-database-outside-the-installation-as-a-resource.md"]
---

# D-187 · A hook before the upgrade refuses moving a bound database outside the installation, the hourly check takes back a former `administratorRole`'s grants, and the database's administrator drops kept data as the managing role, without its password

Amends: [D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md),
which leaves these three to the plan's step 4.

*Amended by [D-196](0196-the-operator-provisions-and-removes-a-deployment-s-data-only-where-the-governance-plane-resolved-it-so-a-moved-database-outside-the-installation-is-refused-however-the-chart-was-applied.md) (accepted, 23 November 2026, not built yet):* the operator provisions and removes a deployment's data only where the governance plane resolved it, so a move is held at the operator however the chart was applied. A render without the cluster, such as Argo CD's, gets no check before the upgrade: "a tool that runs Helm's hooks is refused before anything changes" does not hold for it.

## Context and problem statement

D-170 makes a PostgreSQL database outside the installation a resource that the chart lists. It
decides that an upgrade which removes such an entry, or changes its `host`, `port` or `database`,
while a resource binding names it, is refused before the chart's objects change, and that the
release task refuses it too, as the last check. It leaves to the plan's step what refuses it: "a
hook of the chart before the upgrade or the installer's command, each reading the resource
bindings". The release task alone is too late: it runs in the new governance plane's pod after
Helm has applied the release, so the operator already holds the new location and points a bound
workload at a database where its schema is not
([#1637](https://github.com/EmpoweredHouse/eh-os/issues/1637), item 1).

D-170 also leaves two things about data that a removal keeps. A deployment removed from a
production environment keeps its schema and roles, as on an instance EHOS runs
([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md),
[D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)).
On an instance, the installation's administrator drops them later through CloudNativePG's objects.
Outside, only the managing role administers the roles EHOS made, and nothing should tell a person
to sign in as it. And a role that is no longer the entry's `administratorRole` keeps `ADMIN
OPTION` on every group it was granted, and the memberships it granted with it; D-170 says the step
decides "what takes it back, with what that role granted, without a person signing in as the
managing role".

## Decision drivers

1. A bound workload never reaches a database where its schema is not, and an upgrade never takes
   its way to its data by mistake (D-170).
2. What refuses the upgrade reads the resource bindings, as the release task does, and holds for
   whoever runs the upgrade: `ehosctl`, Helm by hand, or a tool that applies a chart with its
   hooks.
3. Neither the governance plane nor the operator gains a credential or a right it does not have
   ([D-55](0055-operator-realises-environments-and-deployments.md),
   [D-60](0060-ehos-database-apart-and-confined.md), D-170). No pod that stays up holds the
   managing role's password.
4. No person signs in as the managing role, and no statement a guide prints holds a password.
5. EHOS promises only what it can hold; what it cannot see, it says.

## Considered options

What refuses an upgrade that moves a bound database:

1. **A Job of the chart before the upgrade** (a `pre-upgrade` hook): the new release's image reads
   the resource bindings in EHOS's database and compares them with the new list, with the code the
   release task uses.
2. **The chart's templates, with `lookup`**: the render fails when an `EhosDeployment` names a
   resource whose `EhosResource` the new list removes or moves.
3. **`ehosctl`'s upgrade command**, which asks EHOS's API before it runs Helm.

What takes back a former `administratorRole`'s grants:

1. **The check each hour**, which already makes the grant again for the role named: it takes `ADMIN
   OPTION` on a group from any other role the managing role granted it to, with `CASCADE`.
2. **The provisioning Job**, at a binding's next deployment.
3. **The database's administrator**, by the same way as kept data below.

How kept data is dropped later:

1. **The database's administrator, as the managing role without its password**: from PostgreSQL 16
   the role that made the managing role holds `ADMIN OPTION` on it, so it grants itself `SET` on it
   and runs the statements as it with `SET ROLE`. The guide gives the statements.
2. **An action of EHOS's**: a person with a capability asks, and the operator runs the reclaim Job
   and the provisioning Job, asked to remove, for a binding no deployment holds.
3. **The `administratorRole` also gets `ADMIN OPTION` on the owner and runtime roles**, and drops
   them as itself.

## Decision outcome

Chosen: **a Job of the chart before the upgrade**, **the check each hour** and **the database's
administrator as the managing role**, because the first reads the bindings themselves and holds for
every way the chart is upgraded with its hooks, the second takes a grant back by the same Job that
gives it, and the third needs no new right, credential or code in EHOS.

**The upgrade.** The chart writes, for an upgrade, a Job that Helm runs before it changes any object
of the release. It runs the new release's image, connects to EHOS's database as the role the
migrations use, and checks the new list against the registered resources and their bindings, with
the check `Ehos.Resources.register/1` makes: a resource that a binding names and that the new list
removes, moves (`host`, `port` or `database`) or gives another provider, which covers a name moved
between `dataResources.postgres` and `dataResources.external`
([#1637](https://github.com/EmpoweredHouse/eh-os/issues/1637), item 4). It runs before the new
release's migrations, so it reads only columns that every version since D-170 has. It fails with
the names, and Helm then applies nothing of the release: not the operator's settings, not an
`EhosResource`, not the governance plane. The release task refuses the same list, a removal
included, as the last check, for an upgrade run without hooks. A resource that no binding names may
leave the list, and stays registered, as an instance does. An entry that leaves the list leaves its
`EhosResource`, which Helm does not track as a hook's object; the operator deletes one whose name
its settings no longer list.

**A former `administratorRole`.** The check Job makes the grant of each group again for the role
the chart names, each hour and when the entry changes (D-170). It also takes back, from every other
role, a group's `ADMIN OPTION` that the managing role granted, with `CASCADE`, so the memberships
that role granted with it go too. A person who reached an application's data through such a
membership loses it, and the administrator grants it again as the role now named. Without an
`administratorRole`, the check takes back every such grant.

**Kept data.** A deployment removed from a production environment keeps its schema, its two roles
and its two groups, as D-54 keeps them on an instance; EHOS drops nothing there. The guide gives the
database's administrator the statements that drop them, run as their own role: take `SET` on the
managing role, which the role that made it may grant itself; as the managing role, take `SET` on
the owner role, drop the schema as it, and give it back; drop the four roles; take back the `SET`
on the managing role. No password is typed, and the statements name only `ehos_` roles. The binding
stays in EHOS, which does not know the data is gone: a later deployment there is refused by the
data it had ready (D-170), and the administrator binds the application again to start empty.

### Consequences

- Good, because an upgrade by `ehosctl`, by Helm or by a tool that runs Helm's hooks is refused
  before anything changes, and the refusal reads the bindings themselves, with the release task's
  own check.
- Good, because the operator never holds a moved location (#1637, item 1) unless hooks are skipped.
- Good, because a former `administratorRole` loses its reach within the hour, with no person
  signing in as the managing role.
- Good, because dropping kept data needs nothing new in EHOS: no capability, no route, no Job.
- Bad, because every upgrade waits for a Job, with an image pull on a node that lacks it, and the
  Job holds the migration role's password while it runs; its pod needs a network rule to EHOS's
  database. It runs before the migrations, so it reads the database with statements that hold
  across versions, not through EHOS's schemas.
- Bad, because `helm upgrade --no-hooks` skips it. The release task's refusal stays, but by then
  the operator has the new settings. The chart's README says not to skip hooks.
- Bad, because a role taken out of `administratorRole` takes people's memberships with it, which
  the administrator may not expect. The chart's README says so where the value is.
- Bad, because dropping kept data rests on the administrator's role holding `ADMIN OPTION` on the
  managing role, which holds when that role made it; where it does not, only the managing role can.
  The plan's run on each cloud checks it.
- Bad, because EHOS does not know that kept data was dropped by hand: its binding stays, and the
  console cannot say that the schema is gone.

### Confirmation

- A cluster test: an upgrade that removes an entry a resource binding names, one that changes its
  `host`, `port` or `database`, and one that moves its name to the other list, are each refused
  before any object of the chart changes, and the operator's settings stay as they were; an entry no
  binding names leaves the list.
- The release task's test: a list without an entry that a binding names is refused.
- Against a real PostgreSQL 16: the check takes `ADMIN OPTION` from a role it granted it to that is
  not the role named, with the memberships that role granted, and keeps the role named.
- Against a real PostgreSQL 16, with no superuser: the guide's statements, run as the role that made
  the managing role, drop a kept schema and its four roles.

## Pros and cons of the options

### A Job of the chart before the upgrade

- Good, because it reads the bindings, and refuses before Helm applies anything.
- Good, because it holds for every tool that applies the chart with its hooks.
- Bad, because it is one more Job on every upgrade, which holds a database password while it runs.

### The chart's templates, with `lookup`

- Good, because it needs no Job and no database connection.
- Bad, because it reads deployments, not bindings: a binding whose deployment was removed, its data
  kept, is not seen.
- Bad, because `helm template`, and tools that render without the cluster, get nothing from
  `lookup`, so they are not refused.

### `ehosctl`'s upgrade command

- Good, because it can say more, and ask before it upgrades.
- Bad, because Helm run by hand, or another tool, is not refused.

### The check each hour, for a former `administratorRole`

- Good, because it is the Job that gives the grant, and it runs when the entry changes.
- Bad, because it takes people's memberships with no person asking.

### The provisioning Job, for a former `administratorRole`

- Good, because it runs at a deployment, which a person asked for.
- Bad, because a binding with no new deployment keeps the old grant for as long as it has none.

### The database's administrator, for a former `administratorRole`

- Good, because a person decides.
- Bad, because nothing reminds anyone, and the grant stays until someone takes it back.

### The database's administrator as the managing role, for kept data

- Good, because it needs nothing new in EHOS, and no password.
- Bad, because EHOS does not know the data is gone.

### An action of EHOS's, for kept data

- Good, because it is decided and recorded in EHOS, and the binding can go with it.
- Bad, because it is a new capability, route and command that drops production's data, which EHOS
  has never done (D-100), for a rare case.

### `ADMIN OPTION` on the owner and runtime roles for the `administratorRole`

- Good, because the administrator drops them as themselves.
- Bad, because that role could then change the schema and set the roles' passwords, more than
  D-170 gives it, on every binding, all the time.

## More information

Decided under [#1678](https://github.com/EmpoweredHouse/eh-os/issues/1678), step 4 of the plan
[a database outside the installation as a resource](../plans/a-database-outside-the-installation-as-a-resource.md).

Revisit when a company needs EHOS to record that kept data was dropped, or when a provider's
administrator cannot take on the managing role.
