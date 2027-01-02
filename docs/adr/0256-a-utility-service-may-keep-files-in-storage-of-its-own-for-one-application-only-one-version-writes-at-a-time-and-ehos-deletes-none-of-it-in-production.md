---
status: proposed
date: 2026-12-22
decision-makers: []
consulted: [D-52, D-54, D-55, D-56, D-65, D-99, D-100, D-101, D-105, D-119, D-143, D-170, D-172, D-174, D-175, D-185, D-188, D-208, G-2, "#249", "#537", "#624", "#642", "#2546"]
---

# D-256 · A utility service may keep files in storage of its own, for one application, only one version writes at a time, and EHOS deletes none of it in production

*Proposed, not accepted. One of the five questions under
[What the decision-maker is asked](#what-the-decision-maker-is-asked) waits; the others were answered on
22 and 23 December 2026. Nothing here was tried on a cluster. It leaves
[D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md) and
[D-101](0101-a-teardown-deletes-cluster-objects-after-it-commits-keeps-a-schema-s-name-until-its-data-is-gone-and-the-operator-drops-only-what-is-plainly-ephemeral.md)
as they are: EHOS never drops production's data. If accepted, it extends
[D-175](0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md),
which says that a utility service holds nothing between two requests. It amends
[D-65](0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md) (how a
version of such a service is replaced and put back),
[D-55](0055-operator-realises-environments-and-deployments.md) (the operator makes two more kinds of
object, volumes and `StatefulSet`s),
[D-56](0056-what-a-workload-is-given-at-start.md) (two more variables at start),
[D-143](0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)
(a quota counts storage) and
[D-188](0188-a-pull-request-preview-gets-each-utility-service-its-environment-template-names-for-its-application-as-a-copy-of-the-build-in-force-in-a-production-environment.md)
(a copy in a preview gets empty storage).*

## In short

A utility service loses every file it wrote when EHOS replaces it. An AI agent, for example, forgets
its conversations and its sign-ins to AI providers. After this decision, a service can ask for a disk of
a stated size, for one application. Two versions never write at once. When the program that writes the
files changes, EHOS copies the data first, and the new version starts on the copy. If that version does
not start, the old one returns. EHOS deletes no such disk in production, so an administrator removes old
copies by hand. With no room for a copy, EHOS refuses the new version, and the old one continues. A lost
server loses all copies.

## Context and problem statement

D-175 lets EHOS deploy a program with no contract, and lists "a utility service with data of its
own" under "Not designed". It also names that need as a reason to return to the decision. D-188
leaves "a utility service with data of its own in a preview" to a later record of D-175's. This is
that record.

**The need.** The first service that needs it is `hermes-runtime`, the private service of the
EH-Envoy application. It runs [Hermes Agent](https://github.com/NousResearch/hermes-agent/tree/v1.0.8),
read here at v1.0.8. Hermes keeps its conversations in SQLite, its schedules in `cron/jobs.json`
and its sign-ins to AI providers in files, all under one directory, `HERMES_HOME`. Its
documentation says never to run two gateways
[against the same data directory](https://github.com/NousResearch/hermes-agent/blob/v1.0.8/apps/docs/content/en/user-guide/docker.md).
Today all of it goes each time the pod is replaced. The internal pilot of EH-Envoy needs a sign-in
that lasts, a thread and a nightly schedule, so it cannot start before this change is built, in the
format and in the operator both. This is the longest path to that pilot.

**What EHOS does today**, each read in the code at `1fbc6ba8e`:

- `ehos.yaml/v8` refuses a request for storage: `needs` takes no key it does not list
  ([`v8.json`](../../priv/schemas/ehos.yaml/v8.json)). For a service it also refuses
  `needs.database`.
- A workload writes only to `/tmp`, which its pod takes with it
  ([`Ehos.Operator.Workload`](../../lib/ehos/operator/workload.ex)).
- A new version starts before the old one stops: one replica, `maxSurge` 1, `maxUnavailable` 0
  (the same module). Two versions run together for a moment at each change.
- The operator has no right to a `PersistentVolumeClaim` or a `StatefulSet` in an environment
  ([`operator.yaml`](../../deploy/charts/ehos/templates/operator.yaml)), and an environment's quota
  counts no lasting disk ([`values.yaml`](../../deploy/charts/ehos/values.yaml)).
- The operator can already stop a workload and wait until its last pod is gone. It does so before it
  drops an application's data
  ([`Removal`](../../lib/ehos/operator/deployment_controller/removal.ex), #642).

**There is no backup to lean on.** The plan of EH-Envoy says that a copy of PostgreSQL does not hold
the profile of Hermes, and so assumes that EHOS makes such a copy. It does not. Nothing backs up
EHOS's own database or the instances it runs for applications
([when something breaks](../architecture/evidence/when-something-breaks.md),
[#249](https://github.com/EmpoweredHouse/eh-os/issues/249)). Two things are backed up today:
OpenBao, by hand ([INSTALLING.md](../INSTALLING.md)), and a database outside the installation, by
its provider ([D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)).

## Decision drivers

1. Two processes never write the same files, at a change of version and after a failure.
2. No application, environment or later environment of the same name gets data that is not its own.
3. A failed change loses as little as possible, and the operator undoes it with EHOS stopped, as
   D-65 asks ([P-7](../TESTING.md#a1-the-nine-properties)).
4. EHOS deletes none of production's data, by any path (D-100, D-101): no earlier copy, nothing that a
   failed version wrote, and not at a person's request either.
5. One service's files cannot stop the installation, whose databases are on the same disk.
6. Files and services that exist keep working unchanged.
7. The least that serves a pilot on one server, with nothing that a second server would undo.

## Considered options

1. EHOS gives a utility service storage: a directory on a volume that EHOS makes and copies, and in
   production never deletes
2. The service stays without state, and its application holds the state in its own PostgreSQL schema
3. A utility service may ask for a database, as an application does
4. The service copies its files to a store outside the installation, at intervals or after each task

## Decision outcome

Proposed option: **"1. EHOS gives a utility service storage"**, because it is the only one that keeps
what an existing program writes without a change to that program, and that EHOS can hold to one
writer. This record proposes to reject option 2, because the application would build again the
scheduler, the sessions and the connectors that Hermes has. [Its assessment](#2-the-service-stays-without-state) says what
it would give.

### 1. The declaration

- A new version, `ehos.yaml/v9`, adds `needs.storage` with two keys, both required. `v1` to `v8` do not
  change, and a file without `storage` keeps its meaning. A new version of the manifest carries it.
  - `size` is the most that the service may keep.
  - `writer` names the program that writes the files, with its version, such as `hermes-agent-1.0.8`: at
    most 63 letters, digits, dots, dashes and underscores, the first and the last a letter or a digit, as
    the value of a label in Kubernetes is.
- **`writer` decides if the data is copied.** EHOS compares it, as text, with the one that wrote the data.
  When they differ, the new version starts on a copy ([section 4](#4-one-writer-and-which-volume-a-version-starts-on)).
  A team that wants a copy before a change it doubts changes the text. EHOS cannot check that the text is
  true. So the image of `hermes-runtime` takes the version of Hermes from this line.
- Only `kind: service` may ask. An application keeps its data in its schema.
- EHOS chooses the directory, the same for every service: `/srv/storage`. It gives the path in
  `EHOS_STORAGE_PATH` too. The rest of the image stays read-only.
- **Asking is authority; the size and the writer are not.** The presence of `storage` joins the authority
  form ([D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)), as `egress` does. So a promotion that adds storage or takes it away also needs
  `ehos.application.register` ([D-119](0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md)). The size asks the environment for room, as `compute` does, and
  its quota bounds it. But the room of an old volume comes back only when an administrator removes it.
- **Taking storage away deletes nothing.** The next version runs without the directory, and EHOS
  keeps the data as detached. The same service gets it back when it asks again.

Accepted by `ehos.yaml/v9`:

```yaml
schema: ehos.yaml/v9
kind: service
application: hermes-runtime
needs:
  storage:
    size: 2Gi
    writer: hermes-agent-1.0.8
  egress:
    - host: api.openai.com
serves:
  - name: http
    port: 8080
health:
  port: 8080
  ready: /health
  live: /health
```

Refused:

```yaml
schema: ehos.yaml/v9
kind: service
application: hermes-runtime
needs:
  storage:
    size: 2Gi
    writer: hermes-agent-1.0.8
    path: /etc/ehos              # refused: storage takes `size` and `writer` alone
health:
  port: 8080
  ready: /health
  live: /health
```

The schema refuses `path`, in the editor and in CI: a service that chose its directory could cover
the certificate EHOS mounts, or the program in its image. A key that names a volume, a storage class
or a directory of the server is refused for the same reason: it could name what belongs to another
service. Four more are refused:

| Request | Who refuses it | Why |
| --- | --- | --- |
| `needs.storage` in `ehos.yaml/v8` | The schema, today | `needs` takes no key it does not list |
| `needs.storage` with no `writer` | The schema | Nobody would have said if the data needs a copy first |
| `needs.storage` with `kind: application`, or with no `kind` | The schema | An application's data is in its schema, which has an owner and a runtime role |
| `needs.storage` in a service that two applications already call there | EHOS, at the deployment, the request of a promotion and its approval | Storage has one application, below |

| Rejected | What it would give | What it costs |
| --- | --- | --- |
| `size` and `path`, with a list of forbidden paths | An image with a fixed directory needs no change | The list must know the layout of every image |
| Several volumes | Separate sizes for separate data | One copy must hold all of them at one moment; nobody asks for it |
| No `writer`: EHOS compares the images | No line that somebody can forget to change | Each build is a new image, so each change makes a copy |
| A number for the format of the data, in place of the program's version | Fewer copies | The team must know that an older version reads the files. Hermes also refuses files for reasons that its own number does not show (`session_rules/state_compat.py`) |
| Presence as runtime, as `compute` | No second right at a promotion | A person who may only deploy decides that a service starts to keep what callers send |

### 2. Whose data it is

- EHOS's database holds one row for each storage, with an id of its own, the service's id, the
  environment's id and, once one is agreed, the application's id. A volume takes its name from the row's
  id and the id of the deployment that it was made for, never from the service's or the environment's
  name. It is labelled with the ids of the row, the service, the environment and that deployment, with the
  `writer` and with the installation's identifier, and the operator refuses to mount one of another
  storage, service, environment or installation. This holds against a mistake. It does not hold against a
  compromised governance plane or operator: both reach the files, as they reach a database.
- An environment made again under an old name has a new id, so it gets a new row and an empty volume.
  Its namespace is tied to its object as well
  ([D-172](0172-the-operator-ties-an-environment-s-namespace-to-its-object-s-uid-and-deletes-a-namespace-whose-object-is-gone.md)).
- Storage never moves between environments. A promotion moves the build. Production starts empty at
  the service's first deployment there, and keeps its own data after that.
- The chart names the storage class. No file of a service does.

| Rejected | What it would give | What it costs |
| --- | --- | --- |
| A volume named after the service, with no row | No table and no migration | Only the deletion of the namespace protects old data, and EHOS cannot say what exists |
| A resource and a resource binding, as for PostgreSQL ([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md)) | One model for every kind of data | A person binds each volume by hand, when a service can only ever have one |

### 3. Who may use it

**One application.** The service cannot tell its callers apart: a call carries no credential
([G-2](../ADR.md#g-2)). D-175 therefore says that a service must hold nothing that one caller may not
see of another. With storage, that holds only for one caller.

- EHOS refuses a second service agreement while the service has storage in that environment. It
  checks this under the service's row, which every service agreement for it takes and where EHOS
  counts callers today ([`Ehos.Services.Agreements`](../../lib/ehos/services/agreements.ex)). The operator refuses an
  object that names two callers.
- The storage stays that application's after its service agreement is withdrawn. Another application
  can be agreed only once an administrator has removed every volume of the storage, by hand
  ([section 6](#6-limits-a-full-disk-what-stays-and-previews)).
- **What this forces:** a second application needs a service of its own, registered under another
  name, with its own pod, memory and sign-ins. The application decides which person may see what,
  because the service sees one caller and not the person.

| Rejected | What it would give | What it costs |
| --- | --- | --- |
| Several callers, each with a credential | One service for many applications | G-2 closed first, and a program that checks the credential |
| Several callers, kept apart by the service | No work in EHOS | EHOS promises a separation that it cannot check |

### 4. One writer, and which volume a version starts on

A service with storage runs as a `StatefulSet` with one replica. A `Deployment` with the strategy
`Recreate` keeps the order [only for an upgrade](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/):
when a pod is deleted, its replacement starts while the old one is still ending. A `StatefulSet` runs
[at most one pod of one identity](https://kubernetes.io/docs/tasks/run-application/force-delete-stateful-set-pod/),
unless a person deletes a pod by force, or somebody or the cluster deletes the object of its node.

**At each change** the operator, in this order:

1. checks that the volume to start from is there, that there is room for a new one if the change needs it,
   and that no other copy runs on the disk, then stops the measurements ([section 6](#6-limits-a-full-disk-what-stays-and-previews)) and scales the
   service to zero;
2. proves the end: the controller has seen the change and reports no replica, and no pod that may
   still write to the volume is left, a terminating one and a Job's included;
3. copies the volume in use to a new one, if the table below asks for it, in a Job of EHOS's image, and
   leaves the original unchanged;
4. starts the new version on that copy, or on the volume in use when none was made, once no other pod
   mounts it.

The operator deletes each Job with its pod as soon as it has ended, because Kubernetes keeps a volume
for as long as a pod names it.

| What changes | The new version starts on | If it does not start, the previous version returns to |
| --- | --- | --- |
| The build, with the same `writer` and size; or a secret | The volume in use | The same volume, with what the failed version wrote |
| `writer`, or the size | A copy of the volume in use | Its own volume, which nobody touched |
| A person asks for an old volume ([a restore](#5-copies-and-a-restore)) | A copy of that old volume | Its own volume, which nobody touched |
| An upgrade of EHOS writes the workload in another way | The volume in use | Nothing returns, since this version was active already. The operator reports it, as today |

**The volume in use** is the one of the last deployment that was active. Until a version with storage has
been active, it is the one of the latest try. A version that a later one replaces before it was active
counts as failed, and nothing is copied from a volume made for it.

**Old volumes** are all the others: one that an earlier `writer` left, one that a failed version wrote, an
unfinished copy. In production EHOS deletes none of them and writes over none of them. An administrator
removes them, outside EHOS (section 6).

**Who deploys or approves sees it first.** The preview of a deployment and the review of a promotion say
what the version starts on: the same files, with no copy; a copy of so many bytes, whose old volume only
an administrator can remove; the volume of a date and a `writer`; an empty volume; or none, with the data
kept as detached.

**Why not a copy at each change, or never one.** This is what 20 changes of `hermes-runtime` leave, at 2Gi
each, as an environment's quota counts them. A failed change that made a copy leaves one volume more, and
takes the same room as one that worked.

| Way | Volumes | Quota used | With the 8Gi that the chart allows | When a new version does not start |
| --- | --- | --- | --- | --- |
| A copy at each change | 21 | 42Gi | EHOS refuses the 4th change | The previous version returns to files that nobody touched |
| Never a copy | 1 | 2Gi | EHOS refuses none | The previous version gets files that a newer program may have changed. If it refuses them, nothing runs, and only Hermes's archive is left |
| **A copy when `writer` changes, proposed**, if 5 of the 20 bring a new Hermes | 6 | 12Gi | EHOS refuses the 4th new Hermes | After a new Hermes, as in the first row. Otherwise the same Hermes continues with its own files |
| The same, if all 20 bring a new Hermes | 21 | 42Gi | EHOS refuses the 4th change | As in the first row |

The second way would break what the decision-maker agreed to, that the previous version returns by itself:
after a new Hermes it could return only to files that it may refuse. The first keeps that, and costs the
most. The third way is proposed. It makes a copy where the previous version may not read what the new one
wrote, and there the previous version returns to its own data. Where the program is the same, the previous
version can read what the failed one wrote, and keeps it, a renewed sign-in included. What this gives up: a
failed build of the same program can damage files before it is stopped, and they stay damaged. The way back
is then Hermes's archive, or an old volume.

- **How often a new Hermes comes is the team's choice, and it decides the cost.** The 5 is an example.
  Hermes made [21 final releases](https://github.com/NousResearch/hermes-agent/releases) from 21 October
  to 20 December 2026. In them the layout of its database changed 3 times (`SCHEMA_VERSION`, from 32 to
  35). So a team that takes each release pays the last row, mostly for copies that it did not need.
- **A small server does not hold 42Gi.** That is 45 GB, and the default disk is 30 GB, on which the
  installation's own volumes already ask for 29Gi. The quota counts the size asked. The disk holds only
  what the files take, and nobody measured that for Hermes.
- **The money is small, the work is not.** At AWS's example price of
  [0.08 USD for a GB each month](https://aws.amazon.com/ebs/pricing/), 45 GB cost 3.60 USD a month, and
  12Gi cost 1.03 USD. What costs is a larger disk that every database shares, and a person who removes
  volumes by hand.

**What the operator remembers.** Before each step that switches a volume, it writes in the status of the
deployment's object which volume is in use, which are old, detached or being made, and which version and
`writer` wrote each. So it can go on after it stopped halfway, with EHOS stopped too. It starts nothing on
a copy with no mark that it is whole. The mark is on the volume itself, so it outlives the status, and
EHOS never offers an unfinished copy to start from or to restore. While the service stays stopped for the
same change, the Job writes that copy again from the original, which has not changed.

**When a volume is missing or unknown.** If the volume that a change would start from is missing, the
change fails at step 1 and the version in force goes on. If the volume in use is missing when the service
must start, the operator says so and starts nothing. It does the same when it finds a volume of this
storage that the status does not name, as after the object was lost and written again. It then makes its
list again from the labels of the volumes, and a person says in EHOS which one to start from, with the
approval that a restore needs. EHOS records it. The service starts on that volume if it was the one in use
and its `writer` and size are the version's, and on a copy of it otherwise, as in [a restore](#5-copies-and-a-restore).

An old volume that is missing is one that a person removed: the operator takes it off its list. It never
puts an empty volume in the place of a missing one. If no volume of the storage is left, a person says in
EHOS that the data is gone, and EHOS accepts it only when the operator reports the same.

**The Job that copies** mounts the original read-only. It copies a link as a link and never follows one,
and keeps hard links and sparse files as they are. A socket or a device it leaves out. The deployment
gives their number and the first 10 names. One copy runs at a time on a disk, so 2 of them cannot both
count the same free space. A change waits for its turn in step 1, with the service still running. Before
it writes, it checks that the data fits the size asked, and that the disk keeps the free space of section
6 afterwards. It has a deadline, as each Job of the operator has today, and `podReplacementPolicy:
Failed`, so a second copier starts only when the first has ended: by default, Kubernetes [can run two for
a moment](https://kubernetes.io/docs/concepts/workloads/controllers/job/).

**The first version with storage** starts on an empty volume, with nothing to copy. If it does not start,
the version without storage returns, or the service is scaled to zero when there was none, as today. The
next version with the same `writer` and size goes on with that volume. Any other gets an empty one, and
the volume before it becomes an old one. **A version that no longer asks** starts with none. The volume in
use is then detached, and it returns with the previous version if the new one does not start. When the
service asks again, the table above holds for the detached volume.

The service gets 90 seconds to end, not the 30 that Kubernetes gives by default and every workload
has today. Hermes alone waits up to 30 seconds for a scheduled task, then closes its files
(`cron_drain_timeout` in its `hermes_cli/config_defaults.py`).

When a pod is deleted or the server restarts, no version changes, and the `StatefulSet` itself waits for
the old pod to go.

If step 3 fails, for example for want of room, or passes its deadline, the operator proves that the
Job has ended and starts the old version again on its own volume, unless EHOS had stopped it for its size
or for the disk. The unfinished copy stays, as an old volume. The deployment fails with that reason.

**When the end is not proven**, because the node does not answer or a pod stays terminating, the
operator starts nothing and says which pod it waits for. No time limit ends the wait: a limit would
be a guess that the old process is dead. The installation administrator ends it. On one server, they
restart the machine, not k3s alone: its processes end, and the pod goes when the server is back. With
several nodes, they first make sure at the provider that the node is off, and then delete the pod by
force. To delete the node's object does the same, and needs the same proof. The operator cannot see a
wrong answer there, nor a second server started from a copy of the disk.

**When the new version does not start**, the operator does what D-65 does, with the data. A
`StatefulSet` reports no `ProgressDeadlineExceeded`, so the operator counts the same 180 seconds from
the moment when it scales the service to one, so a pod that is never made or placed counts too. Then:

- **Before the deployment has been active once**, the operator stops the new version, proves its end,
  and starts the previous version on the volume that the table above names, unless EHOS had stopped that one
  for its size or for the disk. Nothing is copied back, and each old volume stays as it was.
- **After it has been active**, nothing goes back by itself, as D-65 and
  [D-185](0185-a-stall-belongs-to-the-decision-so-the-governance-plane-writes-the-service-agreements-and-mapped-domains-that-hold-into-a-stalled-object-and-the-operator-takes-callers-from-the-spec-when-it-puts-one-back.md)
  have it. The new version has served, so returning can lose work. A person decides it: a promotion
  of the earlier build, which starts on the volume in use when its `writer` is the same, or
  [a restore](#5-copies-and-a-restore) when it is not.
- **If the previous version does not start either**, the operator leaves the service at zero and names
  both. This can follow when the program changed and `writer` did not. A person then asks for an old
  volume, or for an archive.

The return is automatic because it costs little. With the same `writer`, the previous version sees all that
the failed one wrote. After a new `writer`, what the failed version wrote in those 180 seconds stays in a
volume of its own, and the previous version does not know it. Three things can then go wrong, and the
record accepts them:

| What the failed version may have done | What follows | What limits it |
| --- | --- | --- |
| Renewed a sign-in. A refresh token of Hermes [works once](https://github.com/NousResearch/hermes-agent/blob/v1.0.8/apps/docs/content/en/user-guide/backup-and-transfer.md), and the volume that the previous version returns to holds the used one | The profile must sign in again, by hand | Hermes renews a token that is about to expire, or that the provider refused (`_should_refresh` in its `hermes_cli/auth_codex.py`), and needs no person for it: at its start the gateway resumes interrupted conversations, and it runs what is due. Profiles with an API key are not touched |
| Started a scheduled task and opened a pull request | The previous version does not know, and can run the same occurrence again. By default Hermes runs a missed recurring task once, however late (`cron.catch_up_missed`, read in its `cron/missed_runs.py`) | The application refuses a second result for one schedule and occurrence, however old, below |
| Answered a message | The answer was sent, and the thread does not hold it | Nothing. The person sees both |

Waiting for a person instead would save the sign-in in the first row, and only if that person repairs
the new version rather than return to the old one. It costs the whole service until somebody looks,
at night too. That is why this record proposes the return.

| Rejected | What it would give | What it costs |
| --- | --- | --- |
| `Deployment` with `Recreate`, as the log stores use | Little new code | Two writers when a pod is deleted or evicted |
| `Deployment` that the operator scales to zero first | The proof at a change, with code that exists | The same two writers outside a change |
| `ReadWriteOncePod` as the guard | The cluster refuses a second pod | Kubernetes supports it [only for CSI volumes](https://kubernetes.io/docs/concepts/storage/persistent-volumes/), and k3s's `local-path` is not one |
| A lock file in the directory | A guard against the platform's own mistakes too | EHOS would wrap a program that is not its own. Hermes's own lock stays a second guard, not the proof |
| The new version on the old volume, and a copy put back on failure | One name for the volume for its whole life | A second copy at the worst moment, and one that stops halfway leaves neither whole |
| After a new `writer`, the previous version on the data the new one left | The renewed sign-in is kept | A program may refuse files that a newer version changed; Hermes checks this and refuses what it cannot read (`session_rules/state_compat.py`) |
| Each copy written over the oldest volume | Two volumes, for ever | It deletes production's data, under another name (D-100) |
| Copies that share their unchanged blocks with the original | A copy at each change costs only what changed | Another file system than the server's, or another storage provider. Later, and nothing here prevents it |

### 5. Copies and a restore

Two kinds of copy, by purpose:

| | The copy when `writer` changes | The copy once a day |
| --- | --- | --- |
| For | A new program that does not start, or that turns out wrong | Files damaged or deleted by mistake |
| Made by | EHOS, for every service | The program, if it can. In the pilot, Hermes |
| When | With the service stopped, between the two versions | While the service runs |
| How long it stays | Until an administrator removes it by hand | Hermes keeps its newest 3 |
| What EHOS assumes of the program | That `writer` is true | Nothing. EHOS makes no daily copy in the pilot, and promises none |

**The copy when `writer` changes stays EHOS's.** It is the way back when a new program does not start, so
it cannot depend on that version, or on a command that another program may not have. EHOS makes it with
the service stopped: SQLite in its write-ahead mode keeps one state in several files, and Hermes's
schedules are in yet another, so copying the files of a running service can give a mixture.

**The daily copy is the program's own.** [`hermes backup`](https://github.com/NousResearch/hermes-agent/blob/v1.0.8/apps/docs/content/en/reference/cli-commands.md#hermes-backup)
writes one archive with the conversations, the schedules, the settings and the sign-ins. It copies
each database through SQLite's own backup, so it is safe while Hermes runs, and it says by its exit
code when an archive is not whole. It keeps the newest 3 by default. Hermes can run it on its own
schedule, as [a script with no call to a model](https://github.com/NousResearch/hermes-agent/blob/v1.0.8/apps/docs/content/en/user-guide/features/cron.md).
The archives go in the service's storage and count in its size.

This makes the operator's work in the pilot smaller: no daily timer, no hour to set for each
environment, no list of copies to keep and choose from, and no volumes for 3 daily copies. The service
is not stopped each night, when its schedules run. It does not remove the copy when `writer` changes, nor
the proof before it.

What it costs: a service whose program has no such command has only its old volumes, and the newest of
them is from the last change of `writer`, which can be months ago. The archives are in the storage that
they protect, so a program that deletes its whole directory deletes them too. Hermes deletes older
archives only after a whole one, so the image must limit the archives that are not whole. And EHOS does
not know whether last night's archive was made: Hermes does.

**A restore**, in the pilot:

- **Of an old volume.** A deployment may ask to start from one, with the same approval as any other:
  in production, a promotion
  ([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
  EHOS records which version and `writer` wrote it, so a person can return to an earlier version with data
  it can read. The steps are those of section 4, with the old volume as the original, so it needs room for a
  copy. A restore that does not start changes nothing. After one that does, the volume that was in use is an
  old one too.
- **Of an archive of Hermes.** `hermes import` needs the gateway stopped, and in EHOS a stopped gateway
  is a stopped pod. So the image of `hermes-runtime` imports an archive at its start, before the
  gateway, when a person has marked one, and only
  once, or each restart would undo what came after. That is work in that image, not in EHOS.

**Where, and the keys.** Both kinds stay on the same server, in the same environment. They do not
protect against the loss of the server, or against the deletion of the namespace. They are not
encrypted: the original is beside them, on the same disk. A copy that leaves the server is encrypted
to a public key that the installation holds. The private key is in the company's recovery kit
([D-208](0208-the-company-that-owns-an-installation-owns-its-cloud-account-keeps-a-recovery-kit-and-with-no-administrator-left-gets-in-through-the-provider.md)),
so the server can write such copies and cannot read them. That copy is EHOS's to make, for every
service, with [#249](https://github.com/EmpoweredHouse/eh-os/issues/249). Whether it stops the
service, or takes the archive of a program that says where it leaves one, is decided there. So is who
removes the copies outside, since driver 4 holds for them too.

**With the application's database.** Both know the same tasks, and nothing copies them at one moment.
The rule is one direction: *after a restore, the service's storage may be older than the
application's database, never newer.* So a copy of the storage is taken first and the database's
after it, and a database is never restored to a time before the storage's copy. Hermes keeps the
schedules and decides when a task runs; the application is no second scheduler. It keeps only which
occurrence already gave a result, and refuses a second one however old the occurrence is, because
after a restore Hermes cannot know it and by default runs what it thinks it missed. Empty storage
follows the rule too: a lost volume with a kept database costs the threads, the schedules and the
sign-ins, and repeats no work. A sign-in is never restored for certain, since the copy may hold a used
refresh token.

**What a restore trial shows.** In the pilot's production environment, before anybody uses it. In
a preview the service keeps its schedules off, and nobody can deploy it there by hand to restore it.
Sign a profile in, keep a thread and a schedule, make an archive, let one occurrence finish, damage the
files, restore the archive. The thread and the schedule are back, the finished occurrence gives no
second result, and a profile whose token was used meanwhile says that it needs a sign-in. Then the same
with an old volume.

**What must exist, and when.** The line is the one #249 already draws: before a client's data lives on
a server, it needs copies elsewhere and a restore that was tried.

| | An internal pilot: EmpoweredHouse's own installation, no client's data | Before the first client |
| --- | --- | --- |
| The service's storage | The old volumes, and Hermes's archive once a day, on the same server | A daily copy made by EHOS also leaves the server, encrypted, at most 24 hours old |
| The databases | None needed. The team accepts in writing that losing the server loses them | #249 built, for EHOS's database and the applications'. A database outside the installation meets it for that application |
| The proof | Both restore trials above have passed on that installation | A server made from nothing, with both restored in the order above, repeats no result |
| What a person keeps outside | Each result is outside already, as a pull request; a list of the schedules and of the profiles' settings is in a repository | The recovery kit holds the private key |

| Rejected | What it would give | What it costs |
| --- | --- | --- |
| EHOS makes the daily copy in the pilot too | The same for every service, and EHOS knows that it was made | A stop each night, a timer, and one volume more each day that EHOS may not delete, for what Hermes has already |
| The program's own copy when `writer` changes too | No Job that copies a volume | EHOS asks the program for it, which the operator has no right to do in a pod today; what is written between the archive and the stop is lost; and the way back needs an import into files that the failed version changed |
| A copy of the files while the service runs, made by EHOS | No interruption | A mixture of two moments, seen only at the restore |
| Snapshots of the volume | Seconds, not minutes | `local-path` has none |
| Copies off the server now, before #249 | The service survives the server | It then remembers tasks that no database knows, and against the rule above it is the newer one |

### 6. Limits, a full disk, what stays, and previews

- **Size.** The quota of an environment counts storage as `requests.storage`, in the cluster and in EHOS's
  own check before a deployment ([D-143](0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)). It counts each volume at the size it was made with: the one in
  use, a detached one, each old one, and a new one at the size asked. What the program keeps for itself,
  Hermes's archives among it, is inside the size. `local-path` [cannot make a volume larger](https://github.com/k3s-io/k3s/blob/v1.37.1%2Bk3s1/manifests/local-storage.yaml), so a new
  size makes a copy too. EHOS refuses a size under the bytes last measured, and the Job refuses to copy
  data that does not fit.
- **No room.** EHOS refuses a version that needs a new volume when the quota, or the disk as last
  measured, has no room for it. It does so before anything stops, so the version in force goes on serving.
  The refusal names each volume of this service, the version that wrote it, its date and its bytes, and
  gives what the rest of the environment takes as one sum. EHOS says it earlier too, on the service's page
  and in `ehosctl`, as soon as the next copy would not fit. A version with the same `writer` and size
  needs no new room. So old volumes do not hold back a fix of the service itself, unless somebody lowered
  the quota under what is there (D-143).
- **The default.** The chart allows 8Gi in an environment: one service of 2Gi with 3 old volumes. For
  more, an administrator removes an old volume, or raises the chart's value. Where an installation has a
  ceiling of its own for ephemeral environments and it does not name storage, the chart fills in the
  default, as it does for `ephemeral-storage`. Nothing bounds all environments together ([#624](https://github.com/EmpoweredHouse/eh-os/issues/624)), and the
  volumes that the chart makes for itself already ask for 29Gi, on a server whose default disk is 30 GB.
  So the pilot's server needs a larger disk.
- **A full disk.** `local-path` [enforces no size](https://github.com/rancher/local-path-provisioner/blob/v0.0.37/README.md), and the volumes share the server's disk with every
  database. So EHOS measures: every 5 minutes a short Job mounts the volume read-only, and reports the
  bytes and the number of files that it holds, and the disk's free space. At 80% of the size EHOS warns,
  on the service's page and in `ehosctl`. Past the size, it stops the service and says why. A version that
  asks for more, or a restore, starts it again, and needs room for its copy. EHOS refuses any other
  meanwhile, since it would start on the same full volume or need a copy that does not fit. The new value
  of a secret waits, and is there when the service starts again. With no room the service stays stopped
  until an administrator has removed an old volume, so the warning at 80% is the time to make it. For the
  disk's free bytes and free inodes the chart sets two limits, both above the one at which the server
  starts to evict pods. Under the first, EHOS stops the services with storage of ephemeral environments.
  Under the second and lower one, it stops all of them. They start again by themselves when the space is
  back, and until then EHOS refuses a new version of them.
- **What a measurement cannot say.** A first container of the Job reads the disk's free space and ends, so
  those limits hold also when a count of very many files does not end. One count that fails or passes its
  deadline, or 2 that are missed, show as a fault. A directory that the Job may not open counts as past
  the size. A file that is gone when it reads it is skipped. The Job has a deadline, no secret, no token
  and no network, and its pod counts in the environment's quota. It does not see a file that was deleted
  and is still open, but the disk's free space shows it.
- **What this does not hold.** Between two measurements nothing limits the service. One that writes
  100 MB each second fills 30 GB in 5 minutes. To stop it then frees no room.
- **What stays.** In production, every volume. EHOS deletes none, by any path, so the rule of D-100 and
  D-101 holds as it is written. The governance plane has no route for it, and neither the console nor
  `ehosctl` has a command. The operator has no step that does it and gets no right to it, in any
  environment. An admission policy is the second guard, in every namespace that is not an ephemeral
  environment's. It refuses the operator the deletion of a volume, and a volume with an owner, because the
  cluster deletes what a deleted owner leaves. Neither covers the namespace itself, which the operator may
  delete: there its own check holds, below. In an ephemeral environment all of them go with the namespace,
  and none before. Hermes deletes its own older archives, as its own files.
- **Who removes an old volume.** The installation administrator, outside EHOS, with the access to the
  cluster that they hold already:
  1. In EHOS they read the list. It gives each volume's namespace and exact name in the cluster, and
     whether it is in use, detached, old, failed or unfinished. It also says which version and `writer`
     wrote it, when, from which volume it was copied, and its bytes, measured once more when it becomes
     old. Until the version in force has proved itself, they keep the volume that the one in use was
     copied from. That is not always the newest.
  2. In the cluster they delete the volume's claim. `local-path` then deletes the files at once, and nothing
     brings them back.
  3. The operator sees that it is gone, and EHOS records when. It cannot see who did it.

  [INSTALLING.md](../INSTALLING.md) gets these steps.
- **What guards the data in use from that hand.** Kubernetes only [postpones](https://kubernetes.io/docs/concepts/storage/persistent-volumes/#storage-object-in-use-protection) the deletion of a volume
  that a pod uses, so the data would go at the next change. The operator therefore labels the volume in
  use, or the detached one, and in production an admission policy refuses to delete a volume with that
  label, to everybody. Whoever means it takes the label off first. The operator does not put it back
  before the next change, and shows that it is gone. If the volume in use is being deleted all the same,
  the operator stops nothing and says so. "Everybody" includes the cluster's own controller of namespaces.
  So a production namespace that a person deletes by hand loses its old volumes, keeps the one in use, and
  does not end until a person takes the label off.
- **The end of a service or an environment.** EHOS does not remove a production environment that has
  storage. The operator holds this too: it does not delete a production namespace that has a volume of a
  storage, whoever deleted the object, and to delete a deployment's object leaves its volumes. Today it
  deletes the namespace once no deployment is left in it. When an administrator has removed every volume,
  a holder of `ehos.environment.remove_production` says in EHOS that the data is gone, which is recorded.
  How an application leaves production is [#537](https://github.com/EmpoweredHouse/eh-os/issues/537), and this record gives it no way to delete storage. A
  production namespace whose object is gone is left to a person, data included ([D-174](0174-the-operator-deletes-on-its-own-only-an-ephemeral-environment-s-namespace-and-leaves-a-production-one-whose-object-is-gone-to-a-person.md)).
- **Previews.** A copy of a service in a preview gets empty storage, never production's, so it starts
  with no schedule, no thread and no sign-in. Its secrets are the preview's or its environment
  template's, never production's ([FM-23](../TESTING.md)). A service with storage is told what kind
  of environment it runs in, `EHOS_ENVIRONMENT_TYPE`, `production` or `ephemeral`: today it gets only
  the environment's name. The service uses it to keep schedules and messaging channels off outside
  production. EHOS cannot check that it does.

| Rejected | What it would give | What it costs |
| --- | --- | --- |
| Warn and never stop | A service that never stops for its size | A service that grows slowly fills the disk too, not only one that writes fast |
| A disk with a hard limit | The limit holds at every moment | Another storage provider, or a server set up by hand. Later, and nothing here prevents it |
| Deletion with the last version that asks | Nothing is left behind | One wrong line in a file deletes a client's data |
| EHOS deletes old volumes in production: after a later version, after some days, or when a person selects it | No work by hand, and 2 or 3 volumes for each storage | It drops production's data, against D-100 and D-101. The decision-maker refused it on 23 December 2026 |
| `ehosctl` deletes them with the administrator's own access to the cluster | One command, with the list beside it | It is EHOS's program, so it is a path of EHOS all the same |
| A preview with a copy of production's data | A trial on real threads | A preview that can act as production, with its sign-ins |

### 7. The smallest scope for the pilot, and what waits

**In the pilot**, on one server: `needs.storage` with one application; the `StatefulSet` and the proof
of the end; the copy when `writer` changes, and the return; a restore of an old volume; the quota, the
measurement, the list of volumes and the refusal when there is no room; the two admission policies of
section 6; empty storage in previews. The installation administrator removes old volumes by hand. The
daily archive and its import are in the image of `hermes-runtime`.

**Left for later, on purpose:** daily copies made by EHOS, and copies off the server, with [#249](https://github.com/EmpoweredHouse/eh-os/issues/249); a
second node ([#2546](https://github.com/EmpoweredHouse/eh-os/issues/2546)), where `local-path` ties a volume to its node; a hard limit on the disk; copies that
share their blocks; a copy without an interruption; several callers; storage that moves between
environments; reading the files through EHOS, as a data session reads a schema.

### Consequences

- Good, because a program that keeps files runs in EHOS as it is, and no change of version makes it
  forget them.
- Good, because after a new `writer` or size the operator alone undoes what a failed version did to the
  data, with EHOS stopped.
- Good, because EHOS deletes none of production's data, with no exception to explain, and the cluster
  refuses the operator a volume's deletion there (driver 4).
- Good, because a change that leaves the program as it is needs no room and no copy, and a previous version
  that returns after one keeps a renewed sign-in.
- Good, because a service without storage, and every file that exists, behaves as before.
- Bad, because each change of version stops the service, for the time it takes to end and start, and to
  copy when `writer` changes. Nobody measured it. A task that runs then is cut off.
- Bad, because old volumes pile up on the disk that the databases use: 12Gi after 20 changes with 5 new
  versions of Hermes, and 42Gi with 20.
- Bad, because the 4th new Hermes, failed tries included, waits until an administrator has removed a
  volume by hand, also when it closes a security hole. Mitigation: EHOS warns when the next copy would not
  fit, and the chart's value can be raised in advance.
- Bad, because the services of one environment share its quota, and an old volume gives nothing back. Two
  new `writer`s of one service, or one size typed too large, can hold back the next new program of
  another service, whose people can do nothing about it. Mitigation: the same two.
- Bad, because previews use the same disk. The 6 that an installation allows may ask for 48Gi together, by
  the default, so whoever may deploy only there can bring the disk to its limit. To stop their services
  frees no room, so production's can still stop too, until a preview expires or a person removes it.
  Mitigation: EHOS stops the previews' at a higher limit, before they fill the rest, and the chart can
  give them less (`environments.ephemeral.ceiling`, which must then name every key).
- Bad, because an administrator who removes volumes by hand can remove the wrong one, and nothing brings it
  back. Mitigation: the label and the policy of section 6, for the data in use. An old volume has neither.
- Bad, because EHOS cannot check `writer`. If the program changed and the line did not, a failed change can
  leave nothing that runs, until a person restores an old volume or an archive. Mitigation: the image takes
  the program's version from that line.
- Bad, because a version with the same `writer` that damages the files, before or after it became active,
  leaves no copy from just before it. Mitigation: Hermes's archive, at most a day old, and a changed
  `writer` before a change that the team doubts.
- Bad, because a wrong value of a secret stops such a service until the operator puts the previous
  value back, where it leaves another one serving.
- Bad, because in the pilot a service whose program makes no copy of its own has only its old volumes,
  however old they are.
- Bad, because a service that writes fast can fill the disk before EHOS sees it, and stop every
  database of the installation. The installation administrator then deletes files on the server. A
  disk with a hard limit removes this, later. Before that, one service or a database that fills the
  disk makes EHOS stop every service with storage.
- Bad, because what a person deletes in the service, a leaked key or somebody's personal data, stays in
  each old volume until an administrator removes that volume. To erase it for good is work by hand.
- Bad, because a lost server takes the service's data with it: neither it nor any database has a copy
  elsewhere until #249.
- Bad, because a service that passes its size is stopped, and in production it starts again only with
  a promotion, which needs room for a larger volume beside the full one.
- Bad, because an unproven end holds the service down until a person acts. So does an upgrade of EHOS that
  changes the workload, if the service does not start after it.
- Bad, because what a compromised version leaves in the files outlives the image. A task that it wrote among
  Hermes's schedules runs in each later version, and each copy holds it. The way back is an old volume from
  before it.
- Bad, because the sign-ins that the service makes are files on the server's disk, outside OpenBao
  ([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)).
  Whoever has the server or its disk can read them, as they can read the databases.
- Bad, because the operator gains rights to volumes and to `StatefulSet`s in environments, so a
  compromised one can read, change or delete a service's files. Admission must let one more controller
  set the labels it guards
  ([`operator-admission.yaml`](../../deploy/charts/ehos/templates/operator-admission.yaml)), and it
  holds the operator to the chart's storage class, with no existing volume named. The code that builds
  this adds these reaches to [the threat model](../architecture/cross-cutting/threat-model.md) and to
  [the governance plane's trust boundary](../architecture/cross-cutting/governance-plane-trust.md).
- Bad, because the operator then rolls out two kinds of workload, with two ways to see a stall.
- Bad, because a second application that wants the same service pays for a second one.
- Neutral: a service with storage still records no business event. One that does needs a contract
  ([D-19](../ADR.md#d-19)).

### What the decision-maker is asked

Each has the answer this record proposes. Michał Kurkowski, who decides on this record, answered four of
the five. That does not accept the record, and code that depends on it waits until it is accepted.

1. **May a utility service keep data at all**, for one application, with an interruption at each
   change of version? Proposed: yes. This answer was needed first: the format, the command line and the
   operator all depend on it, and EH-Envoy's pilot on them.

   **Answer, 22 December 2026:** yes.

   The first text of this record also asked here to let EHOS delete an older volume in production.
   **Answer, 23 December 2026:** no. EHOS deletes none of production's data, and D-100 and D-101 do not
   change. What follows is in this text: an administrator removes old volumes by hand, and without that
   work EHOS refuses the 4th new Hermes.
2. **May a pilot start without a copy off the server?** Proposed: yes for EmpoweredHouse's own
   installation with no client's data, and no for the first client, by the table in section 5. This
   one was needed before the pilot starts, because it puts #249 before or after that. "No client's data" is
   a promise that nobody checks, and Hermes reads what is in the repositories that it works on.

   **Answer, 22 December 2026:** yes for that pilot and no for the first client, as proposed. So #249 may
   come after the pilot starts, and comes before the first client.
3. **What happens when a new version does not start?** Proposed: the previous version returns by
   itself until the deployment has been active once. After that a person decides.

   **Answer, 22 December 2026:** as proposed. The text then said that the previous version always returns
   to files that nobody touched. With question 5 that stays true after a new `writer`, and not otherwise.
4. **May EHOS stop a production service by itself**, when it passes its size or when the server's disk is
   nearly full? Proposed: yes. After it passed its size, it starts again only with a version that asks for
   more, or with a restore.

   **Answer, 23 December 2026:** to go on as proposed.
5. **May a new version start on the same files, with no copy first, when the service's file says that the
   same program writes them?** Proposed: yes.

   - **Yes:** 20 changes with 5 new versions of Hermes leave 6 volumes. A previous version that returns
     also gets what the failed one wrote, damage included. A line that is not true can leave nothing that
     runs. Between two new versions of Hermes, its own daily archive is the only fresh copy, in the pilot of
     question 2 too.
   - **No:** each change makes a copy. 20 changes leave 21 volumes, EHOS refuses the 4th change until
     somebody removes one by hand, and a previous version always returns to files that nobody touched.

   This one waits for an answer. It is needed before the format is written, because `writer` is in it.

### Confirmation

None of these tests exists. Each must be written, and [TESTING.md](../TESTING.md) gives it its
identifier. They extend [FM-23](../TESTING.md) (a preview never gets production's values) and
[FM-28](../TESTING.md) (a request the environment cannot meet is refused at the deployment) to storage.

- The schema and EHOS accept and refuse the examples of section 1. A file of `v8` or earlier gives the
  same manifest and the same authority as before.
- A promotion that adds storage or takes it away is refused to an approver without
  `ehos.application.register`; one that changes only the size or `writer` is not.
- A second service agreement is refused while there is storage, also after the first is withdrawn.
- A cluster test: a service that writes its pod's name every 100 ms is replaced, its pod is deleted,
  and its container is killed. No two names overlap in the file.
- A cluster test: a pod that does not end holds the change. Nothing starts, and the deployment names
  the pod. After a restart of the server, the change goes on.
- A cluster test: the operator is stopped after each step of a change, and started again. The change
  ends, no version starts on an unfinished copy, and every volume is still there.
- A cluster test, in a production environment: a new `writer` that becomes active, one that fails, one that
  is replaced before it was active, a copy that passes its deadline, and a restore that fails. Every volume
  ever made is still there, and each old one holds the same bytes as before. The same steps in an ephemeral
  environment, which is then removed, leave none.
- A cluster test: the operator's own account is refused to delete a volume, and in production to give one an
  owner. A cluster administrator is refused to delete the volume in use, and not an
  old one, which then leaves EHOS's list. The operator deletes no production namespace that holds a
  volume. No route of the API, no page and no command of `ehosctl` deletes one.
- A cluster test: a version with the same `writer` starts on the same volume. When it does not become
  ready, the previous one finds its files and what the failed one added. An upgrade of EHOS that changes the
  workload keeps the same volume, and when the pod does not start after it, or after the deployment was
  active, nothing returns.
- A cluster test: a first version with storage that fails. The next one with the same `writer` finds its
  files, and one with another `writer` finds none.
- A cluster test: a service that no longer asks for storage and then asks again finds its files.
- The preview of a deployment and the review of a promotion say which volume the version starts on.
- A cluster test: a wrong value of a secret is put back, and the files written before it are there.
- A cluster test: the objects of a production environment are deleted by hand, and the volumes stay. The
  deployment written again starts nothing until a person names a volume, and then finds the files. An
  unfinished copy is not offered. A volume in use that is missing is never replaced by an empty one, and
  EHOS refuses "the data is gone" while a volume is left. A volume with another storage's labels is not
  mounted.
- EHOS refuses a version that needs a new volume with no room for it, also when it asks for less than the
  version in force. The refusal names this service's volumes and gives the rest as one sum, and the
  version in force goes on serving. A version with the same `writer` and size is then still deployed.
- A cluster test: a version with a new `writer` that writes and never becomes ready is replaced by the
  previous one. The previous one finds its files byte for byte, with the governance plane stopped.
- A cluster test: an environment removed and made again under its name gets empty storage. So does a
  preview's copy of a service that has data in production.
- A cluster test: a service that writes past its size is stopped, and EHOS's database keeps answering. A
  version that asks for no more is then refused. A service stopped for the disk starts again by itself
  when there is space. A second one writes at full speed, and the test records how much disk is left.
- Both restore trials of section 5, on the pilot's installation.
- Before the code of section 4 is written, one measurement on a k3s server: SQLite's locks on
  `local-path`; the time to stop, copy and start with 2 GiB; the bytes that Hermes's files take after a
  week of work; Hermes as the user 65534 in a directory that `local-path` makes for root; and `hermes
  backup` there while Hermes works.

## Pros and cons of the options

### 1. EHOS gives a utility service storage

- Good, because the program needs no change beyond the directory that it is told.
- Good, because EHOS knows what data exists, whose it is and which version wrote it.
- Bad, because EHOS takes on the disk, its copies and their restore, on a server where it does this
  for no database yet.

### 2. The service stays without state

Proposed as rejected. The application would keep the threads, the schedules and the results in its own
schema, and send the service what it needs with each call. This was read in Hermes's documentation and
code, not tried.

- Good, because it needs nothing from the platform: no disk, no stop at a change of version, no new
  right for the operator.
- Good, because it would be enough for a conversation from the application's own pages, where the
  history sent with a call
  [wins over the stored session](https://github.com/NousResearch/hermes-agent/blob/v1.0.8/apps/docs/content/en/user-guide/features/api-server.md),
  and for a model with an API key.
- Bad, because the application builds again what the program has: a scheduler with its catch-up, the
  store of sessions, and a path of its own for each connector, such as Slack. It then follows each
  change of Hermes. The reason to run Hermes is not to write these.
- Bad, because a sign-in with a subscription does not last. A renewed token replaces the used one in a
  file, and a secret of EHOS is read-only to the service.
- Bad, because a thread in Slack loses its context at each change of version: Hermes holds it, and the
  application is not on that path.

### 3. A database for a utility service

- Good, because the binding, the two roles and the schema exist already.
- Bad, because the program must keep its state in PostgreSQL. Hermes keeps SQLite and files, and
  moving them is a fork of it.
- Bad, because a schema has a runtime role and an owner role for migrations that a contract's
  application brings, and any other program must learn.

A service written for EHOS might want it. That is a record of its own.

### 4. Copies to a store outside, at intervals or after each task

- Good, because the operator does not change.
- Bad, because everything after the last copy is lost at each change of version, not only after a
  failure.
- Bad, because nothing stops two versions from writing at once, and then each copies over the other.
- Bad, because the service's sign-ins leave the installation with every copy.

## More information

No issue. The question came from step P01 of EH-Envoy's plan, in the `ehos-hermessed` repository,
decision D03 there. That plan's words on a copy of PostgreSQL need the correction that "Context" gives.

**Red team.** Two runs of one round on 23 December 2026, by the steps of `ehos-core:red-team`. In each,
one session played both sides, since it could start no subagent that only reads. The first found that
section 6 read D-100 and D-101 wrongly: it let EHOS delete an older volume in production. It also found that
a repair could so delete the last good copy. The decision-maker refused any such deletion, and sections 4 to
6 were written again around that. The second run read the new text, and added what a copy only at a new
`writer` gives up, and what the cluster does not hold. Two reviews of the pull request then found cases with
no rule, or with two, and the text gives each one.

If it is accepted, one of the reasons that
[D-182](0182-an-application-reaches-an-ai-model-through-a-model-gateway-open-source-litellm-that-ehos-alone-configures-with-a-key-and-a-budget-that-a-model-agreement-gives-it-in-one-environment.md),
itself proposed, gives against LiteLLM as a utility service becomes weaker: that a service keeps no
data. The others stand, among them that a service cannot tell its callers apart.

Revisit this decision when an installation has a second node, when two applications need one service
with data, when the measured interruption is too long for a service in use, or when #249 is built.
