---
status: proposed
date: 2026-12-22
decision-makers: []
consulted: [D-52, D-54, D-56, D-65, D-99, D-105, D-119, D-143, D-170, D-172, D-174, D-175, D-185, D-188, D-208, G-2, "#249", "#537", "#642", "#2546"]
---

# D-256 · A utility service may keep files in storage of its own, for one application, and a new version starts on a copy, only after the old one has ended

*Proposed. Three questions under [What the decision-maker is asked](#what-the-decision-maker-is-asked)
are open, and nothing here was tried on a cluster. If accepted, it extends
[D-175](0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md),
which says that a utility service holds nothing between two requests. It amends
[D-65](0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md) (how a
version of such a service is replaced and put back),
[D-56](0056-what-a-workload-is-given-at-start.md) (two more variables at start),
[D-143](0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)
(a quota counts storage) and
[D-188](0188-a-pull-request-preview-gets-each-utility-service-its-environment-template-names-for-its-application-as-a-copy-of-the-build-in-force-in-a-production-environment.md)
(a copy in a preview gets empty storage).*

## In short

A utility service loses every file it wrote when EHOS replaces it. An AI agent, for example, forgets
its conversations, its schedules and its sign-ins to AI providers. After this decision, a service
can ask for a disk of a stated size. Only one application may use that service. EHOS stops the old
version, makes sure that it has ended, copies the data and then starts the new version. If the new
version does not start, the old one continues with its own data. The service is unavailable during
each change. The copies stay on the same server, so they do not protect against the loss of the
server. EHOS makes no backup of its databases today either.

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
the profile of Hermes, and so assumes that EHOS makes such a copy. It does not. Nothing backs up EHOS's own
database or the instances it runs for applications
([when something breaks](../architecture/evidence/when-something-breaks.md),
[#249](https://github.com/EmpoweredHouse/eh-os/issues/249)). Two things are backed up today:
OpenBao, by hand ([INSTALLING.md](../INSTALLING.md)), and a database outside the installation, by
its provider ([D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)).

## Decision drivers

1. Two processes never write the same files, at a change of version and after a failure.
2. No application, environment or later environment of the same name gets data that is not its own.
3. A failed change loses as little as possible, and the operator undoes it with EHOS stopped, as
   D-65 asks ([P-7](../TESTING.md#a1-the-nine-properties)).
4. One service's files cannot stop the installation, whose databases are on the same disk.
5. Files and services that exist keep working unchanged.
6. The least that serves a pilot on one server, with nothing that a second server would undo.

## Considered options

1. EHOS gives a utility service storage: a directory on a volume that EHOS makes, copies and deletes
2. The service stays without state, and its application holds the state in its own PostgreSQL schema
3. A utility service may ask for a database, as an application does
4. The service copies its files to a store outside the installation, at intervals or after each task

## Decision outcome

Proposed option: **"1. EHOS gives a utility service storage"**, because it is the only one that keeps
what an existing program writes without a change to that program, and that EHOS can hold to one
writer. Option 2 is rejected because the application would build again the scheduler, the sessions
and the connectors that Hermes has. [Its assessment](#2-the-service-stays-without-state) says what
it would give.

### 1. The declaration

- A new version, `ehos.yaml/v9`, adds `needs.storage` with one key, `size`. `v1` to `v8` do not
  change, and a file without the key keeps its meaning. A new version of the manifest carries it.
- Only `kind: service` may ask. An application keeps its data in its schema.
- EHOS chooses the directory, the same for every service: `/srv/storage`. It gives the path in
  `EHOS_STORAGE_PATH` too. The rest of the image stays read-only.
- **Asking is authority; the size is not.** The presence of `storage` joins the authority form
  ([D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)), as `egress` does. So a
  promotion that adds storage or takes it away also needs `ehos.application.register`
  ([D-119](0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md)).
  The size asks the environment for room, as `compute` does, and its quota bounds it.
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
    path: /etc/ehos              # refused: storage takes `size` alone
health:
  port: 8080
  ready: /health
  live: /health
```

The schema refuses `path`, in the editor and in CI: a service that chose its directory could cover
the certificate EHOS mounts, or the program in its image. A key that names a volume, a storage class
or a directory of the server is refused for the same reason: it could name what belongs to another
service. Three more are refused:

| Request | Who refuses it | Why |
| --- | --- | --- |
| `needs.storage` in `ehos.yaml/v8` | The schema, today | `needs` takes no key it does not list |
| `needs.storage` with `kind: application`, or with no `kind` | The schema | An application's data is in its schema, which has an owner and a runtime role |
| `needs.storage` in a service that two applications already call there | EHOS, at the deployment, the request of a promotion and its approval | Storage has one application, below |

| Rejected | What it would give | What it costs |
| --- | --- | --- |
| `size` and `path`, with a list of forbidden paths | An image with a fixed directory needs no change | The list must know the layout of every image |
| Several volumes | Separate sizes for separate data | One copy must hold all of them at one moment; nobody asks for it |
| Presence as runtime, as `compute` | No second right at a promotion | A person who may only deploy decides that a service starts to keep what callers send |

### 2. Whose data it is

- EHOS's database holds one row for each storage, with an id of its own, the service's id, the
  environment's id and, once one is agreed, the application's id. The volume takes its name from the
  row's id, never from the service's or the environment's name. It is labelled with all of these and
  with the installation's identifier, and the operator refuses to mount one whose labels differ.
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
  checks this under the environment's lock, where it counts callers today
  ([`Ehos.Services.Agreements`](../../lib/ehos/services/agreements.ex)). The operator refuses an
  object that names two callers.
- The storage stays that application's after its service agreement is withdrawn. Another application
  can be agreed only once a person has deleted the storage.
- **What this forces:** a second application needs a service of its own, registered under another
  name, with its own pod, memory and sign-ins. The application decides which person may see what,
  because the service sees one caller and not the person.

| Rejected | What it would give | What it costs |
| --- | --- | --- |
| Several callers, each with a credential | One service for many applications | G-2 closed first, and a program that checks the credential |
| Several callers, kept apart by the service | No work in EHOS | EHOS promises a separation that it cannot check |

### 4. One writer

A service with storage runs as a `StatefulSet` with one replica. A `Deployment` with the strategy
`Recreate` keeps the order [only for an upgrade](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/):
when a pod is deleted, its replacement starts while the old one is still ending. A `StatefulSet` runs
[at most one pod of one identity](https://kubernetes.io/docs/tasks/run-application/force-delete-stateful-set-pod/),
unless a person deletes a pod by force.

**At each change of version** the operator, in this order:

1. scales the service to zero;
2. proves the end: the controller has seen the change and reports no replica, and no pod that mounts
   the volume is left, a terminating one included;
3. deletes the volume kept from the change before this one, then copies the volume in use to a new
   one, in a Job of EHOS's image, and keeps the one it copied unchanged;
4. starts the new version on the new volume.

The service gets 90 seconds to end, not the 30 that Kubernetes gives by default and every workload
has today. Hermes alone waits up to 30 seconds for a scheduled task, then closes its files
(`cron_drain_timeout` in its `hermes_cli/config_defaults.py`).

A restart of the same version, after a change of a secret, takes steps 1, 2 and 4 on the same volume,
with no copy. When a pod is deleted or the server restarts, no version changes and the `StatefulSet`
itself waits for the old pod to go. If step 3 fails, for example for want of room, the operator starts the
old version again on its own volume, and the deployment fails with that reason.

**When the end is not proven**, because the node does not answer or a pod stays terminating, the
operator starts nothing and says which pod it waits for. No time limit ends the wait: a limit would
be a guess that the old process is dead. The installation administrator ends it. They make sure at
the provider that the server is off, then delete the pod by force with the cluster's own access. The
operator cannot see a wrong answer there, nor a second server started from a copy of the disk.

**When the new version does not start**, the operator does what D-65 does, with the data. A
`StatefulSet` reports no `ProgressDeadlineExceeded`, so the operator counts the same 180 seconds from
the start of the new pod. Then:

- **Before the deployment has been active once**, the operator stops the new version, proves its end,
  and starts the previous version on the volume that it last wrote. That volume was never touched, so
  nothing is copied back. The volume of the failed version is kept, unused, until the next change.
- **After it has been active**, nothing goes back by itself, as D-65 and
  [D-185](0185-a-stall-belongs-to-the-decision-so-the-governance-plane-writes-the-service-agreements-and-mapped-domains-that-hold-into-a-stalled-object-and-the-operator-takes-callers-from-the-spec-when-it-puts-one-back.md)
  have it. The new version has served, so returning loses work. A person decides it, as
  [a restore](#5-copies-and-a-restore).
- A first deployment that fails is scaled to zero, as today. Its volume is kept.

The return is automatic because it loses only what the failed version wrote in those 180 seconds.
Three things can still go wrong in them, and the record accepts them:

| What the failed version may have done | What follows | What limits it |
| --- | --- | --- |
| Renewed a sign-in. A refresh token of Hermes [works once](https://github.com/NousResearch/hermes-agent/blob/v1.0.8/apps/docs/content/en/user-guide/backup-and-transfer.md), and the volume that is put back holds the used one | The profile must sign in again, by hand | Hermes renews only a token that is about to expire (`_should_refresh` in its `hermes_cli/auth_codex.py`), but needs no person for it: at its start the gateway resumes interrupted conversations, and it runs what is due. Profiles with an API key are not touched |
| Started a scheduled task and opened a pull request | The previous version does not know, and can run the same occurrence again: Hermes catches up for as long as [2 hours](https://github.com/NousResearch/hermes-agent/blob/v1.0.8/apps/docs/content/en/user-guide/features/cron.md) | The application refuses a second result for one schedule and occurrence, below |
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
| The previous version on the data the new one left | The renewed sign-in is kept | A program may refuse files that a newer version changed; Hermes checks this and refuses what it cannot read (`session_rules/state_compat.py`) |

### 5. Copies and a restore

Two kinds of copy, by purpose:

| | The copy at a change of version | The copy once a day |
| --- | --- | --- |
| For | A new version that does not start, or that turns out wrong | Files damaged or deleted by mistake |
| Made by | EHOS, for every service | The program, if it can. In the pilot, Hermes |
| When | With the service stopped, between the two versions | While the service runs |
| What EHOS assumes of the program | Nothing | Nothing. EHOS makes no daily copy in the pilot, and promises none |

**The copy at a change of version stays EHOS's.** It is the way back when a version does not start, so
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
environment, no list of copies to keep and choose from, and 2 volumes for each storage instead of 5
(the one in use, the one kept and 3 daily copies). The service is not stopped each night, when its schedules run. It does not remove the copy at
a change of version, nor the proof before it.

What it costs: a service whose program has no such command has only the volume kept from the last
change. The archives are in the storage that they protect, so a program that deletes its whole
directory deletes them too. And EHOS does not know whether last night's archive was made: Hermes
does.

**A restore**, in the pilot:

- **Of the volume kept from the last change.** A deployment may ask to start from it, with the same
  approval as any other: in production, a promotion
  ([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
  EHOS records which version wrote it, so a person can return to an earlier version with data it can
  read. The volume in use then becomes the one kept, and nothing is copied. If that start fails, the
  version in force returns to its own volume, as in section 4, and the older one has been written to.
- **Of an archive of Hermes.** `hermes import` needs the gateway stopped, and in EHOS a stopped gateway
  is a stopped pod. So the image of `hermes-runtime` imports an archive at its start, before the
  gateway, when a person has marked one. That is work in that image, not in EHOS.

**Where, and the keys.** Both kinds stay on the same server, in the same environment. They do not
protect against the loss of the server, or against the deletion of the namespace. They are not
encrypted: the original is beside them, on the same disk. A copy that leaves the server is encrypted
to a public key that the installation holds. The private key is in the company's recovery kit
([D-208](0208-the-company-that-owns-an-installation-owns-its-cloud-account-keeps-a-recovery-kit-and-with-no-administrator-left-gets-in-through-the-provider.md)),
so the server can write such copies and cannot read them. That copy is EHOS's to make, for every
service, with [#249](https://github.com/EmpoweredHouse/eh-os/issues/249). Whether it stops the
service, or takes the archive of a program that says where it leaves one, is decided there.

**With the application's database.** Both know the same tasks, and nothing copies them at one moment.
The rule is one direction: *after a restore, the service's storage may be older than the
application's database, never newer.* So a copy of the storage is taken first and the database's
after it, and a database is never restored to a time before the storage's copy. Hermes keeps the
schedules and decides when a task runs; the application is no second scheduler. It keeps only which
occurrence already gave a result, and refuses a second one, because after a restore Hermes cannot
know it. Empty storage follows the rule too: a lost volume with a kept database costs the threads, the
schedules and the sign-ins, and repeats no work. A sign-in is never restored for certain, since the
copy may hold a used refresh token.

**What a restore trial shows.** In an ephemeral environment: sign a profile in, keep a thread and a
schedule, make an archive, let one occurrence finish, damage the files, restore the archive. The
thread and the schedule are back, the finished occurrence gives no second result, and a profile whose
token was used meanwhile says that it needs a sign-in. Then the same with the volume kept from a
change of version.

**What must exist, and when.** The line is the one #249 already draws: before a client's data lives on
a server, it needs copies elsewhere and a restore that was tried.

| | An internal pilot: EmpoweredHouse's own installation, no client's data | Before the first client |
| --- | --- | --- |
| The service's storage | The volume kept from the last change, and Hermes's archive once a day, on the same server | A daily copy made by EHOS also leaves the server, encrypted, at most 24 hours old |
| The databases | None needed. The team accepts in writing that losing the server loses them | #249 built, for EHOS's database and the applications'. A database outside the installation meets it for that application |
| The proof | Both restore trials above have passed on that installation | A server made from nothing, with both restored in the order above, repeats no result |
| What a person keeps outside | Each result is outside already, as a pull request; a list of the schedules and of the profiles' settings is in a repository | The recovery kit holds the private key |

| Rejected | What it would give | What it costs |
| --- | --- | --- |
| EHOS makes the daily copy in the pilot too | The same for every service, and EHOS knows that it was made | A stop each night, 5 volumes for each storage, a timer and a list to choose from, for what Hermes has already |
| The program's own copy at a change of version too | No Job that copies a volume | EHOS asks the program for it, which the operator has no right to do in a pod today; what is written between the archive and the stop is lost; and the way back needs an import into files that the failed version changed |
| A copy of the files while the service runs, made by EHOS | No interruption | A mixture of two moments, seen only at the restore |
| Snapshots of the volume | Seconds, not minutes | `local-path` has none |
| Copies off the server now, before #249 | The service survives the server | It then remembers tasks that no database knows, and against the rule above it is the newer one |

### 6. Limits, a full disk, retention, deletion and previews

- **Size.** The quota of an environment counts storage as `requests.storage`, in the cluster and in
  EHOS's own check before a deployment
  ([D-143](0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)).
  It counts twice the size asked: the volume in use, and the one kept from the last change. What the
  program keeps for itself, Hermes's archives among it, is inside the size. A new size comes with a
  new version, which gets a new volume anyway. One smaller than the data fails the copy, and so the
  deployment.
- **A full disk.** `local-path` [enforces no size](https://github.com/rancher/local-path-provisioner/blob/v0.0.37/README.md),
  and the volumes share the server's disk with every database. So EHOS measures: every 5 minutes a
  short Job mounts the volume read-only and reports what it holds. At 80% of the size EHOS warns, on
  the service's page and in `ehosctl`. Past the size it stops the service and says why. A version
  that asks for more, or a restore, starts it again. Between two measurements nothing holds the
  service.
- **Retention.** The volume kept from a change goes at the next change. Hermes deletes its own older
  archives. Detached storage stays until a person deletes it, and counts in the quota.
- **Deletion.** In an ephemeral environment, the storage goes with the environment. In production a
  person deletes it: a decision of its own, recorded, with the service's name typed, for a holder of
  `ehos.environment.remove_production`. It deletes the kept volume too and cannot be undone. EHOS refuses
  it while a version that asks for the storage is in force. It needs a path of its own because
  nothing withdraws an application from production today
  ([#537](https://github.com/EmpoweredHouse/eh-os/issues/537)). A production namespace whose object
  is gone is left to a person, data included
  ([D-174](0174-the-operator-deletes-on-its-own-only-an-ephemeral-environment-s-namespace-and-leaves-a-production-one-whose-object-is-gone-to-a-person.md)).
- **Previews.** A copy of a service in a preview gets empty storage, never production's, so it starts
  with no schedule, no thread and no sign-in. Its secrets are the preview's or its environment
  template's, never production's ([FM-23](../TESTING.md)). A service with storage is told what kind
  of environment it runs in, `EHOS_ENVIRONMENT_TYPE`, `production` or `ephemeral`: today it gets only
  the environment's name. The service uses it to keep schedules and messaging channels off outside
  production. EHOS cannot check that it does.

| Rejected | What it would give | What it costs |
| --- | --- | --- |
| Warn and never stop | A service that never stops for its size | One service fills the disk, and every database of the installation stops |
| A disk with a hard limit | The limit holds at every moment | Another storage provider, or a server set up by hand. Later, and nothing here prevents it |
| Deletion with the last version that asks | Nothing is left behind | One wrong line in a file deletes a client's data |
| A preview with a copy of production's data | A trial on real threads | A preview that can act as production, with its sign-ins |

### 7. The smallest scope for the pilot, and what waits

**In the pilot**, on one server: `needs.storage` with one application; the `StatefulSet` and the proof
of the end; the copy at each change and the return; a restore of the volume that was kept; the quota
and the measurement; deletion by a person; empty storage in previews. The daily archive and its import
are in the image of `hermes-runtime`.

**Left for later, on purpose:** daily copies made by EHOS, and copies off the server, with
[#249](https://github.com/EmpoweredHouse/eh-os/issues/249); a second node
([#2546](https://github.com/EmpoweredHouse/eh-os/issues/2546)), where `local-path` ties a volume to
its node; a hard limit on the disk; a copy without an interruption; several callers; storage that moves
between environments; reading the files through EHOS, as a data session reads a schema.

### Consequences

- Good, because a program that keeps files runs in EHOS as it is, and no change of version makes it
  forget them.
- Good, because what a failed change does to the data is undone by the operator alone, with EHOS
  stopped.
- Good, because a service without storage, and every file that exists, behaves as before.
- Bad, because each change of version stops the service, for the time the service takes to end and
  the copy takes to finish. Nobody measured it. A task that runs then is cut off.
- Bad, because in the pilot a service whose program makes no copy of its own has one copy only, from
  the last change of version, however old that is.
- Bad, because a lost server takes the service's data with it: neither it nor any database has a copy
  elsewhere until #249.
- Bad, because each storage holds twice the size asked on the disk that the databases use.
- Bad, because a service that passes its size is stopped, and in production it starts again only with
  a promotion.
- Bad, because an unproven end holds the service down until a person acts.
- Bad, because the sign-ins that the service makes are files on the server's disk, outside OpenBao
  ([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)).
  Whoever has the server or its disk can read them, as they can read the databases.
- Bad, because the operator gains rights to volumes and to `StatefulSet`s in environments, and
  admission must let one more controller set the labels it guards
  ([`operator-admission.yaml`](../../deploy/charts/ehos/templates/operator-admission.yaml)).
- Bad, because the operator then rolls out two kinds of workload, with two ways to see a stall.
- Bad, because a second application that wants the same service pays for a second one.
- Neutral: a service with storage still records no business event. One that does needs a contract
  ([D-19](../ADR.md#d-19)).

### What the decision-maker is asked

Each has the answer this record proposes.

1. **May a utility service keep data at all**, for one application, with an interruption at each
   change of version? Proposed: yes. This answer is needed first: the format, the command line and
   the operator all wait for it, and EH-Envoy's pilot waits for them.
2. **May a pilot start without a copy off the server?** Proposed: yes for EmpoweredHouse's own
   installation with no client's data, and no for the first client, by the table in section 5. This
   one is needed before the pilot starts, and it moves #249 before or after it.
3. **What happens when a new version does not start?** Proposed: the previous version returns by
   itself, on its own data, until the deployment has been active once. After that a person decides.
   This one is needed before the operator's copy and return are written, not before the format.

### Confirmation

None of these tests exists. Each must be written, and [TESTING.md](../TESTING.md) gives it its
identifier. They extend [FM-23](../TESTING.md) (a preview never gets production's values) and
[FM-28](../TESTING.md) (a request the environment cannot meet is refused at the deployment) to storage.

- The schema and EHOS accept and refuse the examples of section 1. A file of `v8` or earlier gives the
  same manifest and the same authority as before.
- A promotion that adds storage or takes it away is refused to an approver without
  `ehos.application.register`; one that changes only the size is not.
- A second service agreement is refused while there is storage, also after the first is withdrawn.
- A cluster test: a service that writes its pod's name every 100 ms is replaced, its pod is deleted,
  and its container is killed. No two names overlap in the file.
- A cluster test: a pod that does not end holds the change. Nothing starts, and the deployment names
  the pod.
- A cluster test: a version that writes and never becomes ready is replaced by the previous one. The
  previous one finds its files byte for byte, with the governance plane stopped.
- A cluster test: an environment removed and made again under its name gets empty storage. So does a
  preview's copy of a service that has data in production.
- A cluster test: a service that writes past its size is stopped, and EHOS's database keeps
  answering.
- Both restore trials of section 5, on the pilot's installation.
- Before the code of section 4 is written, one measurement on a k3s server: SQLite's locks on
  `local-path`; the time to stop, copy and start with 2 GiB; Hermes as the user 65534 in a directory
  that `local-path` makes for root; and `hermes backup` there while Hermes works.

## Pros and cons of the options

### 1. EHOS gives a utility service storage

- Good, because the program needs no change beyond the directory that it is told.
- Good, because EHOS knows what data exists, whose it is and which version wrote it.
- Bad, because EHOS takes on the disk, its copies and their restore, on a server where it does this
  for no database yet.

### 2. The service stays without state

Rejected. The application would keep the threads, the schedules and the results in its own schema, and
send the service what it needs with each call. This was read in Hermes's documentation and code, not
tried.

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

This record was not red-teamed. `ehos-core:red-team` runs before it is accepted.

If it is accepted, one of the reasons that
[D-182](0182-an-application-reaches-an-ai-model-through-a-model-gateway-open-source-litellm-that-ehos-alone-configures-with-a-key-and-a-budget-that-a-model-agreement-gives-it-in-one-environment.md),
itself proposed, gives against LiteLLM as a utility service becomes weaker: that a service keeps no
data. The others stand, among them that a service cannot tell its callers apart.

Revisit this decision when an installation has a second node, when two applications need one service
with data, when the measured interruption is too long for a service in use, or when #249 is built.
