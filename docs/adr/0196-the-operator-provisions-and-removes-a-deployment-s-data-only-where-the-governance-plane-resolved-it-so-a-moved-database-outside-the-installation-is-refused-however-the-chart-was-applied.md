---
status: accepted
date: 2026-11-23
decision-makers: [Emil]
consulted: []
---

# D-196 · The operator provisions and removes a deployment's data only where the governance plane resolved it, so a moved database outside the installation is refused however the chart was applied

## Context and problem statement

A database outside the installation is an entry of the chart's `dataResources.external`, with a
`host`, a `port` and a `database`
([D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)).
An entry that a resource binding names may not be taken away, moved, or moved to or from
`dataResources.postgres`.
[D-187](0187-a-hook-before-the-upgrade-refuses-moving-a-bound-database-outside-the-installation-the-hourly-check-takes-back-a-former-administrator-role-s-grants-and-the-database-s-administrator-drops-kept-data.md)
holds that with two refusals: a Job of the chart before the upgrade, and the register in
`bin/migrate`, the governance plane's init container, as the last check.

The first refusal does not always run. The chart writes the Job only when Helm's `lookup` finds the
Secrets that the Job signs in with, so a render without the cluster, `helm template` or Argo CD,
gets no Job ([#1772](https://github.com/EmpoweredHouse/eh-os/issues/1772)). `helm upgrade
--no-hooks` skips it, and it lets the upgrade go on when EHOS's database does not answer. Then only
the register refuses, after the tool applied the new objects and the new release's migrations ran.
The register keeps the old list and the new governance plane does not start. But the operator
takes each resource's provider and location from its settings alone (`Ehos.Operator.Environment`,
`Data.provider/2`, `Removal`), which already hold the new list. For a moved entry, once the check
of the new location passes (`Data.External`, `fit/3`), the operator:

- points each bound deployment's connection, the copy's `uri` that is its `DATABASE_URL`, and its
  network rule at the new location (`Data.Passwords`, `Binding.network_policy/2`);
- runs the provisioning Job there, which refuses a binding whose data was ready when the schema is
  not there (`DataGone`), and makes an empty schema for one whose data was not ready;
- runs a teardown's removal and reclaim Jobs there, with no check first (`Removal.External`).

A name moved from an instance to `dataResources.external`, or the other way, takes the other
provider's path in the same way. An outside entry taken away from the list takes the instance's
path: the provisioning waits for an instance that is not there, and a removal runs the instance's
steps.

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
3. **The place in the deployment's spec.** The governance plane writes where it resolved the
   binding, from the register, into each `EhosDeployment`'s `spec.data`. The operator provisions,
   writes a connection or a network rule, and runs a Job for the binding only where its settings
   say the same.
4. **The operator reads the register.** The operator signs in to EHOS's database and reads the
   resource's row before it acts.
5. **The operator remembers the place.** The operator writes into the `EhosDeployment`'s status
   where it provisioned, and refuses another place later.

## Decision outcome

Chosen option: **"The place in the deployment's spec"**, because it closes every way the check
before the upgrade does not run, at the part that acts for the binding, with the register's own
answer, and with no new credential, right or Job.

**The governance plane.** Every decision of a deployment with data writes, into `spec.data`, the
resource's registered place as `location`, beside `resource` and `schema`:
`{provider: external, host, port, database}` for a database outside the installation, and
`{provider: cloudnativepg}` for an instance. A secret rotation, which builds its deployment from the
latest one's spec (`Ehos.Deployments.Rotation`), writes the place from the register again into
every spec with data, one whose data is dropped with it included. The register refuses a list that moves a bound entry (D-187), so
the place a decision writes is never a moved one.

**The operator.** Before it reads the check's result, writes a password, a connection or a network
rule, starts a provisioning, removal or reclaim Job, or makes a data session's role for a binding,
the operator compares `spec.data.location` with its settings. The provider must be the one its settings give the
resource, and for a database outside the installation, the host, port and database must be the
entry's; a host and the same host with one trailing dot are one place, as the register counts them
([#1774](https://github.com/EmpoweredHouse/eh-os/issues/1774)). A resource that the settings no
longer list as outside, for a `location` that says it is, is a move too. A `spec.data` with no
`location`, decided before this record, is read as `provider: cloudnativepg`: a deployment on an
instance goes on as before, and one on a database outside the installation waits. When the two
differ, the deployment waits with the reason `ResourceMoved`, which names the place the binding was
made at and the one the settings give, and says to put the entry back. A removal waits with the
same reason and drops nothing. A teardown on a database marked gone compares only the provider: it
drops nothing there (D-192), but deletes the passwords only of a binding made outside.

**The check.** Before it starts the check Job of a database outside the installation, the operator
compares the entry with the `location` of every `EhosDeployment` bound to that resource. When one
differs, it starts no Job, and writes `Fit` false with the reason `ResourceMoved`, so the
governance plane refuses new deployments there too. An entry that no deployment names may move,
and is checked at its new place.

**The definition.** `EhosDeployment` gains `spec.data.location`. Its rule that `spec.data` does not
move admits `location` on an object that has none, never takes it away, and holds
`location.provider` once it is there. It leaves the host, port and database free to change, so
that a host given again with or without its trailing dot is written; the operator, not the
definition, holds them to the settings. A spec written again from an earlier decision (D-65)
carries that decision's place, which came from the same register. One from a decision made before
this record has no place: the governance plane writes the place from the register into it, as a
rotation does, so a write never takes `location` away from an object that has one.

**What this amends in D-187.** The refusal before the upgrade stays as it is. What the operator does
when it did not run changes: the operator keeps the new settings, but provisions and removes no
binding's data at a place the register did not resolve. D-187's good consequence, that a tool that
runs hooks is refused before anything changes, does not hold for Argo CD; with this record, a move
is held before the operator acts for a binding, however the chart was applied. The check of the
resource is held only by deployments: see the consequences.

### Consequences

- Good, because a move is held at the operator whether the chart was applied by Helm, by
  `helm template` and `kubectl`, by Argo CD, with `--no-hooks`, or while EHOS's database did not
  answer; a change of provider and an entry taken away included.
- Good, because the guard reads the register's answer through a field the governance plane
  already owns, with no new credential or right.
- Good, because no upgrade, sync or install runs anything more.
- Bad, because the check is held only by deployments. A resource binding with no
  `EhosDeployment`, a removed production environment's kept data for one, does not hold it: the
  operator runs the check Job at the moved place, as the managing role, as soon as the entry
  changes and then on its schedule. Where its lines pass, it grants the groups of that database's
  schemas to the `administratorRole` and takes them back from every other role (D-187), which can
  take people's memberships on a database that a binding was not made at. The governance plane,
  which may only read the `EhosResource`, cannot write the registered place there.
- Bad, because while a bound entry stays moved, every deployment and every removal bound to it
  waits. An ephemeral environment's teardown waits for its deployments, and the register keeps a
  binding while an object names its schema, so environments on that resource are not taken down
  until the entry is put back.
- Bad, because `EhosDeployment`'s definition gains a field, and both parts change. A deployment on
  a database outside the installation decided before has no place, and waits until it is deployed
  again; its removal waits too, and only a person who removes its finalizer by hand lets it go.
  While the flag stays, only installations in development have one. One decided before on an
  instance whose name then moves outside is held; one decided before outside whose name moves to
  an instance is not.
- Bad, because the guard holds against a mistake, not against a part someone has taken over. An
  operator someone has taken over skips the comparison, as it can run any Job (the threat model's
  row for that database). A governance plane someone has taken over can write any place, but the
  operator's settings still bound where the Jobs it starts connect, so the comparison can only
  refuse.
- Neutral: the administrator who moved an entry by mistake puts it back, as D-187 already says;
  the deployments then go on.

### Confirmation

- `Ehos.Operator.DeploymentControllerTest`:
  - a deployment whose `location` names another host, port or database than the settings' entry
    waits with `ResourceMoved`, and no password, copy, network rule or Job is written;
  - the same host with one trailing dot is no move;
  - a `location` with `provider: cloudnativepg` for a resource the settings list as outside, and
    one with `provider: external` for a resource they do not, wait with `ResourceMoved`;
  - a `spec.data` with no `location` on a resource the settings list as outside waits with
    `ResourceMoved`;
  - a removal whose place differs starts no Job and deletes no Secret;
  - a teardown on a database marked gone deletes the passwords of a binding made outside, and not
    those of one whose `location` says `cloudnativepg`;
  - a `spec.data` with no `location` on an instance is provisioned as before;
  - no check Job starts for an entry that a bound deployment's `location` does not name, and the
    `EhosResource` reports `ResourceMoved`;
  - no data session's role is made for a binding whose place differs.
- The governance plane's test of the deployment's spec (`Ehos.Deployments.Cluster`): a binding to a
  database outside the installation writes the registered place, one on an instance writes
  `provider: cloudnativepg`; and `Ehos.Deployments.Rotation`'s test: a rotation writes the place
  the register holds now; and `Ehos.Deployments.Realisation`'s test: an earlier decision with no
  place, written again over an object that has one, is written with the register's place.
- The definition's test: an update that changes `location.provider` or takes `location` away is
  refused; one that adds `location` to an object without one, and one that adds or removes a
  trailing dot of the host, are admitted.
- A cluster test (`test/cluster/external_resource_test.exs`): an upgrade with `--no-hooks` that
  moves a bound entry's host to a second name of the same server, whose check passes, leaves the
  deployment waiting with `ResourceMoved`, its copy's `uri` and its network rule as they were.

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

### The place in the deployment's spec

- Good, because it holds for every way of applying the chart, at the part that acts for a binding.
- Good, because the place comes from the register, which already refuses the move.
- Bad, because a field is added to the definition, a decision made before on a database outside
  the installation waits, and a binding with no deployment does not hold the check.

### The operator reads the register

- Good, because it reads the register's state as it is now, for every binding, one with no
  deployment included.
- Bad, because the operator gets a credential to EHOS's database and a network rule to it. The
  operator never connects to a database
  ([D-55](0055-operator-realises-environments-and-deployments.md)), and
  [D-60](0060-ehos-database-apart-and-confined.md)'s rules do not admit it there.

### The operator remembers the place

- Good, because only the operator changes.
- Bad, because the operator's own memory, not the register, says where the data is: a first
  provisioning after a move has no memory, and a deployment whose data was not ready gets an empty
  schema at the moved location.
- Bad, because a status is lost when its object is made again.

## More information

Decided under [#1772](https://github.com/EmpoweredHouse/eh-os/issues/1772), which holds the facts
and the discussion; [#1824](https://github.com/EmpoweredHouse/eh-os/pull/1824) says the limit as it
is now. Amends D-187. Accepted by the user on 23 November 2026. Built in its own pull
request, before `dataResources.externalUnderDevelopment` goes; that pull request changes the threat model's rows
for a database outside the installation.

Revisit if Helm or Argo CD gives a render without the cluster a way to run a check before it
applies, if the check of the resource gets the registered place by another way, or if the operator
gets the register's state by another way.
