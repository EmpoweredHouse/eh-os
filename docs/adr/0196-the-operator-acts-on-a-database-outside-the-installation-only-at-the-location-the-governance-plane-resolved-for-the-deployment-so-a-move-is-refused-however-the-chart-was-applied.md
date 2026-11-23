---
status: proposed
date: 2026-11-23
decision-makers: []
consulted: []
---

# D-196 · The operator acts on a database outside the installation only at the location the governance plane resolved for the deployment, so a move is refused however the chart was applied

## Context and problem statement

A database outside the installation is an entry of the chart's `dataResources.external`, with a
`host`, a `port` and a `database`
([D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)).
An entry that a resource binding names may not be taken away or moved.
[D-187](0187-a-hook-before-the-upgrade-refuses-moving-a-bound-database-outside-the-installation-the-hourly-check-takes-back-a-former-administrator-role-s-grants-and-the-database-s-administrator-drops-kept-data.md)
holds that with two refusals: a Job of the chart before the upgrade, and the register in
`bin/migrate`, the governance plane's init container, as the last check.

The first refusal does not always run. The chart writes the Job only when Helm's `lookup` finds the
Secrets of EHOS's database, so a render without the cluster, `helm template` or Argo CD, gets no Job
([#1772](https://github.com/EmpoweredHouse/eh-os/issues/1772)). `helm upgrade --no-hooks` skips it,
and it lets the upgrade go on when EHOS's database does not answer. Then only the register refuses,
after the tool applied the new objects and the new release's migrations ran. The register keeps the
old location and the new governance plane does not start; but the operator takes the location from
its settings alone (`Ehos.Operator.Environment`), which already hold the new one. Once the check of
the new location passes (`Data.External`, `fit/3`), the operator:

- points each bound deployment's connection, the copy's `uri` that is its `DATABASE_URL`, and its
  network rule at the new location (`Data.Passwords`, `Binding.network_policy/2`);
- runs the provisioning Job there, which refuses a binding whose data was ready when the schema is
  not there (`DataGone`), and makes an empty schema for one whose data was not ready;
- runs a teardown's removal and reclaim Jobs there, with no check first (`Removal.External`).

D-187 names `--no-hooks` among its bad consequences, and says that "an upgrade by `ehosctl`, by
Helm or by a tool that runs Helm's hooks is refused before anything changes". That does not hold
for Argo CD, which runs hooks but gets none from this chart. #1824 says the limit in the chart's
README, `resources-and-schemas.md` and the threat model. The feature is behind
`dataResources.externalUnderDevelopment`; this record decides how the refusal holds before the flag
goes.

## Decision drivers

1. A bound workload never reaches a database where its schema is not, and EHOS drops nothing at a
   place a binding was not made at (D-170, D-187), however the chart was applied.
2. The guard reads what the register holds, the bindings' truth, not what the values say now.
3. Neither the governance plane nor the operator gains a credential or a right it does not have.
4. Every upgrade, every Argo CD sync and the first install cost no more than they do now.
5. The refusal says what holds the deployment, where the administrator reads it.

## Considered options

1. **Say it.** Keep D-187 as built, with #1824's text. Nothing else changes.
2. **Render the check without `lookup`.** The Job's Secrets become optional, and the Job checks
   nothing when they are not there. It renders on every render: `pre-upgrade` for Helm, which
   Argo CD maps to `PreSync`.
3. **The location in the deployment's spec.** The governance plane writes the location it resolved
   from the register into each `EhosDeployment`'s `spec.data`. The operator provisions, writes a
   connection or a network rule, and runs a Job there only when its settings name that location.
4. **The operator reads the register.** The operator signs in to EHOS's database and reads the
   resource's row before it acts.
5. **The operator remembers the location.** The operator writes into the `EhosDeployment`'s status
   the location it provisioned at, and refuses another later.

## Decision outcome

Chosen option: **"The location in the deployment's spec"**, because it closes every way the check
before the upgrade does not run, at the part that acts on the location, with the register's own
answer, and with no new credential, right or Job.

**The governance plane.** When it decides a deployment bound to a database outside the
installation, it writes the resource's registered `host`, `port` and `database` into `spec.data`
as `location`, beside `resource` and `schema`. A resource on an instance has no location, and gets
none. The register refuses a list that moves a bound entry (D-187), so the location a decision
writes is never a moved one.

**The operator.** For a binding whose `spec.data` has a `location`, the operator compares it with
the entry of its settings, before it reads the check's result, writes a password, a connection or
a network rule, or starts a provisioning, removal or reclaim Job. A host and the same host with
one trailing dot are one location, as the register counts them
([#1774](https://github.com/EmpoweredHouse/eh-os/issues/1774)). When they differ, the deployment
waits with the reason `ResourceMoved`, which names the two locations and says to put the entry
back. A removal waits with the same reason, and drops nothing. A database marked gone keeps its
location (D-192), so a teardown there compares it too before it deletes the passwords.

**What was decided before.** A `spec.data` without a `location`, written by an earlier version, is
taken as before: nothing is compared. While the flag stays, no installation outside development
has one; a new decision writes the field.

**What this amends in D-187.** The refusal before the upgrade stays as it is. What the operator does
when it did not run changes: the operator keeps the new settings, but acts at no moved location.
D-187's good consequence, that a tool that runs hooks is refused before anything changes, does not
hold for Argo CD; with this record, every way of applying the chart is refused before the operator
acts on a moved location. The check of the new location still runs, as the managing role.

### Consequences

- Good, because a move is held at the operator whether the chart was applied by Helm, by
  `helm template` and `kubectl`, by Argo CD, with `--no-hooks`, or while EHOS's database did not
  answer.
- Good, because the guard reads the register's answer through a field the governance plane
  already owns, with no new credential or right.
- Good, because no upgrade, sync or install runs anything more.
- Bad, because `EhosDeployment`'s definition gains a field, and both parts change: the governance
  plane writes it, the operator compares it. A `spec.data` decided before has no guard, until the
  application is deployed again.
- Bad, because the operator still has the moved settings: the check Job of the resource runs at
  the new location as the managing role, and the new `EhosResource` reports what it found there.
- Bad, because a governance plane someone has taken over can write any location. It can already
  decide any deployment, and the operator's settings still bound where the operator connects:
  the comparison only refuses.
- Neutral: the administrator who moved an entry by mistake puts it back, as D-187 already says;
  the deployments then go on.

### Confirmation

- `Ehos.Operator.DeploymentControllerTest`: a deployment whose `spec.data.location` differs from
  the settings' entry waits with `ResourceMoved`; no password, copy, network rule or Job is
  written. The same with a trailing dot is no move. A removal whose location differs starts no
  Job and deletes no Secret. A `spec.data` without a location is provisioned as before.
- The governance plane's test of the deployment's spec (`Ehos.Deployments.Cluster`): a binding to a
  database outside the installation writes the registered location; one on an instance writes
  none.
- A cluster test (`test/cluster/external_resource_test.exs`): an upgrade with `--no-hooks` that
  moves a bound entry's host leaves the deployment waiting with `ResourceMoved`, its copy's `uri`
  and its network rule as they were.

## Pros and cons of the options

### Say it

- Good, because it costs nothing, and the text is already merged.
- Bad, because a bound workload can be pointed at a moved database, and a teardown can drop there,
  whenever the check before the upgrade does not run.

### Render the check without `lookup`

- Good, because Argo CD then runs the check before it syncs.
- Bad, because `helm template` with `kubectl apply` applies the Job with everything else, and
  `--no-hooks` and an unanswering database still skip it.
- Bad, because every Argo CD sync runs a Job that pulls the image and may wait 90 seconds for EHOS's
  database.

### The location in the deployment's spec

- Good, because it holds for every way of applying the chart, at the part that acts.
- Good, because the location comes from the register, which already refuses the move.
- Bad, because a field is added to the definition, and an earlier decision has no guard.

### The operator reads the register

- Good, because it reads the register's state as it is now.
- Bad, because the operator gets a credential to EHOS's database and a network rule to it. The
  operator never connects to a database
  ([D-55](0055-operator-realises-environments-and-deployments.md)), and
  [D-60](0060-ehos-database-apart-and-confined.md)'s rules do not admit it there.

### The operator remembers the location

- Good, because only the operator changes.
- Bad, because the operator's own memory, not the register, says where the data is: a first
  provisioning after a move has no memory, and a deployment whose data was not ready gets an empty
  schema at the moved location.
- Bad, because a status is lost when its object is made again.

## More information

Decided under [#1772](https://github.com/EmpoweredHouse/eh-os/issues/1772), which holds the facts
and the discussion; [#1824](https://github.com/EmpoweredHouse/eh-os/pull/1824) says the limit as it
is now. Amends D-187. Built after the user accepts it, in its own pull request, before
`dataResources.externalUnderDevelopment` goes.

Revisit if Helm or Argo CD gives a render without the cluster a way to run a check before it
applies, or if the operator gets the register's state by another way.
