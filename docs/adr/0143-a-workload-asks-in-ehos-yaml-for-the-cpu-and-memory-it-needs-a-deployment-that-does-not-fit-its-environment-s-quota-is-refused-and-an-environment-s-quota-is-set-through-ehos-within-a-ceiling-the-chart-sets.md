---
status: accepted
date: 2026-10-25
decision-makers: [Emil]
consulted: [D-51, D-57, D-90, D-98, "#983", "#637", "#624"]
---

# D-143 · A workload asks in `ehos.yaml` for the CPU and memory it needs, a deployment that does not fit its environment's quota is refused, and an environment's quota is set through EHOS within a ceiling the chart sets

## Context and problem statement

How much CPU and memory an application gets is decided once for the whole installation, in the
Helm chart, and the application has no say in it:

- `environments.quota` and `environments.limits` in `deploy/charts/ehos/values.yaml` are the
  `ResourceQuota` and `LimitRange` of every environment that is not ephemeral. The operator writes
  them (`Ehos.Operator.Environment`), and refuses an `EhosEnvironment` of that kind whose spec
  names a quota of its own.
- `ehos.yaml/v6` has no key for a workload's resources. `Ehos.Operator.Workload` writes no
  `resources` on the serving container, the migration or the seed, so each takes the
  `LimitRange`'s defaults: 100m of CPU and 256 MiB requested, a 512 MiB memory limit, at most 2 GiB.
- An ephemeral environment gets its quota from its template, within
  `environments.ephemeral.ceiling` ([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)).
- The console and the API show the quotas and what is used, and change none of them
  ([D-90](0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)).

Three things follow, which #983 names:

1. An application that needs 1 GiB of memory gets 512 MiB, unless the administrator raises the
   default for every container of every application.
2. Several production environments ([D-57](0057-several-production-environments-and-resources-apart.md))
   cannot be given different quotas.
3. A change of production's quota or limits is a `helm upgrade`, which the console, the API,
   `ehosctl` and the audit record never see.

A deployment that does not fit is not refused either. It is written to the cluster, its new pod is
refused by the quota or waits as `Pending`, and the rollout is reported stalled three minutes later.

Issue #983 began with a question: why is production not made from a template, as an ephemeral
environment is? A template is a decision made in advance for someone else, copied when an
environment is made. Production is made once by an administrator, and should follow a change of its
quota at once. So the answer is not a template, but two parts:

- what a workload needs, said by the application;
- what an environment may hold, set through EHOS.

Both are costly to reverse. The first is a schema version that applications come to rely on
([D-51](0051-ehos-yaml-is-defined-by-ehos.md)). The second is a new place where production's limits
live.

## Decision drivers

1. **The application says what it needs, and the administrator keeps the last word on what an
   environment may hold.** Neither decides the other's half.
2. **A deployment that cannot fit is refused before it reaches the cluster**, with the reason, and
   the refusal is recorded like any other (FM-21). It is not left `Pending` for want of room in a
   quota EHOS knows of.
3. **Every change of what an environment may hold is a recorded decision**, the same through the
   console, the API and `ehosctl` ([D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md), P-4).
4. **A small server is not filled by accident.** The chart, which whoever runs the server controls,
   bounds what any environment may be given, as D-98's ceiling does for ephemeral ones.
5. **Simple to declare, hard to get wrong.** A developer names few numbers, and none that lets a
   pod be killed for using what it asked for.
6. **Nothing changes for an application that says nothing**, and nothing changes for an
   installation whose administrator sets nothing.

## Considered options

**How a workload says what it needs**

1. `needs.compute` with two values: `cpu`, a request with no CPU limit, and `memory`, a request
   that is also the limit. The migration and the seed get the same.
2. Kubernetes' own model: `requests` and `limits` for `cpu` and `memory`, for the serving container
   and apart for the migration and the seed.
3. Sizes the installation defines, such as `small`, `medium` and `large`, named in `ehos.yaml`.
4. Option 1 with the number of replicas.

**Where a production environment's quota comes from**

1. Its own quota and limits, set by whoever holds `ehos.environment.manage` through the console,
   the API and `ehosctl`, within a ceiling the chart sets. Without them, the chart's, as today.
2. Derived from what the deployed workloads ask for, within the chart's ceiling.
3. From the chart only, as today.

**When a workload in an ephemeral environment asks for more than its template's quota**

1. Its deployment is refused, naming the template, what is missing and the ceiling.
2. The environment's quota grows to fit, up to `environments.ephemeral.ceiling`.

**Who may change what a workload asks for**

1. Whoever may deploy it.
2. Whoever may register the application (`ehos.application.register`), as for `needs.egress`
   ([D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)).

**How a deployment is held to its environment's quota**

1. The governance plane checks it at deploy, from its own rows, counting a rollout's second copy.
2. Kubernetes alone, as today.

**When an administrator lowers a quota below what is deployed**

1. It is taken, and the decision names the workloads that no longer fit their next rollout.
2. It is refused until those workloads ask for less or are withdrawn.

**When the chart lowers a ceiling below what an environment was given**

1. The operator applies the ceiling's values, and reports the quota clamped.
2. The operator refuses the environment's object (`QuotaRefused`), and the namespace keeps what it
   had, as D-98 has it today.

## Decision outcome

Chosen:

- **`needs.compute` with `cpu` and `memory`** (1), in a new version `ehos.yaml/v7`;
- **an environment's own quota within a chart ceiling** (1);
- **a refusal** when an ephemeral environment's quota is too small (1);
- **deploy alone** to change what a workload asks for (1);
- **a check by the governance plane at deploy** (1);
- **a lowered quota taken**, naming what no longer fits (1);
- **a lowered ceiling applied** by the operator (1), which amends D-98.

The assistant proposed each of them, and the user chose them on 25 October 2026, under #983. The
reviews of the record found the last two, the rollout's room, the lock, and the priority of EHOS's
own pods; the user chose those the same day, and accepted the record.

**What a workload asks for.**

`ehos.yaml/v7` is v6 with one key more, `needs.compute`:

```yaml
needs:
  compute:
    cpu: 250m     # requested; the workload may use more when the node has it
    memory: 1Gi   # requested, and the most it may use
```

- `cpu` is a Kubernetes quantity of CPU. It becomes the container's request, and no CPU limit is
  set, as today: a workload that needs more is slowed down, never killed.
- `memory` is a quantity of bytes. It becomes both the request and the limit, so the quota counts
  the workload's peak and the workload never holds memory the quota did not count. Its own limit
  never kills it below what it asked for. A node short of memory can still evict it or kill it,
  as it can any pod, and priority (below) decides who goes first.
- Either key may be left out, and that resource then takes the environment's `LimitRange` default,
  as every container does today.
- The schema checks that each value is a quantity of at most 20 characters, and nothing more. How
  much is too much is the environment's to say (below), not the format's.
- The migration and the seed run with the same values as the serving container. A pod's request is
  then the same whichever container runs.
- `ephemeral-storage` keeps the `LimitRange`'s defaults (#586), and the number of replicas stays
  one. Each can come in a later version, by a key added.

A v6 file is the same file in v7 with `schema` naming v7: v6 has no `needs.compute`, and asks for
the defaults. `eh_os_contract_auth` carries the v7 schema, and the manifest that keeps its keys
gets a version of its own ([D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)).

**The check at deploy.** Before the governance plane writes an `EhosDeployment`, it works out
whether the deployment fits the environment it goes to. It works from what it decided, not from
what the cluster reports:

- **What it counts.** Every key the environment's quota bounds: `requests.cpu`, `requests.memory`,
  `limits.memory`, `ephemeral-storage`'s requests and limits, and `pods`.
- **What it adds up.**
  - The steady state: one copy of every application's workload in force in that environment, the
    new version in place of the one it replaces.
  - Room for one rollout: one extra copy, the larger of the largest workload in that steady state
    and the copy this deployment replaces, since a rollout runs the old and the new copy together
    (`maxUnavailable: 0`, `maxSurge: 1`). An environment that keeps this room can roll out any one
    of its workloads at a time: the new one, a secret's rotation, or one restart.
  - The Job that grants the runtime role its schema. The operator runs it for a new or changed
    binding, and again after an upgrade of EHOS, before the workload's rollout starts, beside the
    copy running now. It asks for 50m of CPU and 128 MiB, with a 256 MiB limit, and the
    `LimitRange`'s default for `ephemeral-storage`. The larger of it and the rollout's extra copy
    is counted.

  The total must be within the environment's quota (below), taken at the lower of what was set
  and the chart's ceiling now, key by key, as the operator applies it. A ceiling lowered under an
  environment narrows what its next deployment may use at once.
- **Defaults.** A workload that names no `needs.compute`, or leaves a key out, counts at the
  environment's `LimitRange` defaults in force when the check runs, since Kubernetes gives them to
  its pods at their next start. `ephemeral-storage` always does.
- **Its numbers.** The governance plane keeps each deployment's own `needs.compute` in its row when
  it records it, and resolves the defaults when it checks, so the check sums rows and decodes no
  manifest.
- **One at a time.** The check and the write it allows happen in one transaction, under the
  advisory lock on the environment's id that every deployment, rotation and promotion already takes.
  A change of the quota takes the same lock. Two such decisions are then made one after the other,
  never both against the same old total. Their rollouts can still overlap in the cluster (below).
- **One container.** Each value must be within the `LimitRange`'s `max`.
- **A refusal.** A deployment that does not fit is refused and recorded (FM-21). The reason names
  the resource, how much is needed, how much is left, and whose quota it is: the environment's own,
  its template's, or the chart's.
- **A promotion** to production
  ([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md))
  is checked the same way, against production's quota, when it is decided.
- **A rotation** of a secret (`deployment.rotate`) adds nothing to the steady state, and the room
  for a rollout is kept for it. It is never refused for room. Under a quota narrowed or clamped
  below what is deployed, it is decided and recorded, and its new pod may then wait on Kubernetes'
  quota, as D-65 has a stalled rollout keep the copy that serves.
- **The review** of a deployment shows what it asks for and whether it fits.

This check refuses early and says why. Kubernetes' quota stays what actually enforces it, and
catches what the check cannot see: a pod left over from an earlier version, or rollouts that
overlap in the cluster, such as two applications deployed seconds apart, `rotate_lagging` moving
several at once, or a change of the chart or an upgrade of EHOS that restarts every workload. Those
may wait on Kubernetes' quota until the one before them is done. The operator
also parses the compute values in an `EhosDeployment`'s spec (`Ehos.Cluster.Quantity`), and refuses
a spec whose values are not quantities, as it does a quota.

**An environment's own quota.**

- **Who sets it.** An environment that is not ephemeral may be given a quota and limits of its own
  by whoever holds `ehos.environment.manage`, through the console, the API and `ehosctl`.
- **What it is.** It has the shape a template's has. The quota is merged key by key over
  `environments.quota`. The limits replace `environments.limits` for each resource they name. The
  same checks hold it (`Ehos.Cluster.Quota`).
- **The ceiling.** The chart gets a new value, `environments.ceiling`, the most such an environment
  may be given. Empty means `environments.quota`, so out of the box an environment's own quota
  may only narrow the chart's. Raising it is a `helm upgrade` by whoever runs the server, who knows
  how much the server holds. The governance plane is given `environments.quota`,
  `environments.limits` and `environments.ceiling`, as it is given the ephemeral ones.
- **The record.** Each change is one decision, `environment_quota.set`, recorded with what it was
  and what it became. Clearing it returns the environment to the chart's values.
- **Where it goes.** The governance plane writes it into the environment's `EhosEnvironment` spec.
  The operator applies it, and holds it to `environments.ceiling` as a second check. It no longer
  refuses a quota in a spec that is not ephemeral.
- **Above the ceiling.** The operator cannot tell a ceiling lowered under a spec from a spec
  written too high, and treats both alike: it applies each key at the lower of the spec and the
  ceiling, holds the limits' `max` and defaults to that clamped quota, and reports the quota as
  clamped in the environment's status. Lowering the ceiling then takes effect at once, as whoever
  runs an overloaded server needs it to. The same holds for `environments.ephemeral.ceiling`, which
  amends D-98: there the operator refused the object (`QuotaRefused`) and the namespace kept what it
  had. A key the ceiling does not bound is kept, as today, since it only narrows the namespace. The
  operator still refuses a value that is not a quantity.
- **Narrowing.** A quota may be lowered below what the workloads deployed there need, and the
  administrator keeps the last word. Their running pods are not stopped. The decision records which
  workloads no longer fit their next rollout, and the console, the API and `ehosctl` show them.
  Their next deployment is refused until the quota or their request changes. A rotation is not,
  as above.
- **The ephemeral ceiling's default** stays `environments.quota`, the chart's own, not
  `environments.ceiling`.

**Ephemeral environments.** Nothing changes in how they get their quota. A deployment that does not
fit its template's quota is refused like any other, and the reason names the template and the
ceiling. The quota does not grow on its own. The template is the administrator's decision of how
much one ephemeral environment may hold on this server.

**Authority.** Changing `needs.compute` takes nothing beyond `ehos.application.deploy`. A workload
gets only what its environment's quota, set by an administrator, leaves for it.

**EHOS's own pods first.** A workload's request is now real room taken on the node, and the
environments' quotas together may promise more than the node has (below). EHOS's own pods, its
databases, OpenBao and the ingress controller get a `PriorityClass` above every workload's, and an
ephemeral environment's workloads one below production's. When memory runs short, the scheduler
then places EHOS before any application, and production before a trial, also after a node restarts.
It does so by preemption, as Kubernetes does by default: a pending pod of EHOS evicts a running
workload, and a pending production pod a running trial. That is meant. A trial gives way to
production, and an application to the platform it runs on.

**What a compromised governance plane gains.** It can set any environment's quota within the chart's
ceiling, down to nothing, so that no pod there starts again. It could already withdraw every
deployment and remove every environment
([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)),
so this is no new reach. The operator's hold to the ceiling keeps it from raising any quota beyond
what whoever runs the server allowed. [D-90](0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)
holds: the governance plane writes the `EhosEnvironment`, and the operator writes the
`ResourceQuota`.

### Consequences

**Good**

- An application that needs 1 GiB of memory says so, and gets it in every environment whose quota
  allows it. No other application's default moves.
- A deployment that cannot fit is refused with a reason, before the cluster, instead of stalling
  three minutes later with an event only `kubectl` shows.
- Two production environments can hold different quotas, and every change of one is recorded and
  made through the same three interfaces as every other decision.
- The ephemeral and the production quota are one shape, one module, one form and one API. Each
  has a chart ceiling that whoever runs the server sets.

**Bad**

- **A new schema version.** `ehos.yaml/v7` is one every application moves to before it can ask
  for resources, and `eh-os-contract` has to carry it.
  - Mitigation: the move is adding one key. A v6 file keeps working with the defaults.
- **No burst of memory.** Memory as both request and limit means a workload whose memory spikes
  asks for its peak, and the quota reserves the peak.
  - Mitigation: that is the price of a limit that never kills a workload below what it asked for.
    A separate limit can be a key added in a later version, if an application needs one.
- **One size for the migration.** The migration and the seed cannot ask for more than the serving
  container.
  - Mitigation: a key added later, when a migration needs it.
- **The check can drift from the cluster.** It counts EHOS's own rows, not the cluster, so it can
  differ from what the cluster holds, for instance a pod of an earlier version still terminating.
  - Mitigation: Kubernetes' quota still refuses, and the console shows what is used (D-90). The
    check errs only as far as a rollout stalling, as today.
- **The sum is not bounded, and a deployer can now reach it.** The ceiling bounds each
  environment, not their sum: two production environments each at the ceiling, or six ephemeral
  ones each at theirs, can promise more than the server has. Today every container asks for the
  defaults, so the quotas are rarely reached. With `needs.compute`, whoever may deploy can fill
  each quota on purpose, and a pod that fits its quota then waits for the node as `Pending`.
  #624 names the same gap for disk.
  - Mitigation: EHOS's own pods and production come first by priority (above). The scheduler
    places them first, and evicts a trial or an application when that makes room. Priority cannot
    make room the node does not have, so a pod of EHOS that does not fit even then still waits. Out
    of the box the ceiling is today's quota. Whoever raises it runs the server.
- **One application can crowd out another in a shared environment.** An application that asks for
  much leaves little for the others in its environment. Another application's next deployment,
  a security fix among them, can then be refused. Out of the box the ceiling is the chart's quota,
  so EHOS cannot raise it without a `helm upgrade`. A promotion approved by the first application's
  process owner does not protect the second.
  - Mitigation: the refusal names the quota and what each workload takes, and the administrator can
    lower the first application's room only by withdrawing it. A share per application within an
    environment is left to when two applications share a production environment.
- **A narrowed quota defers its cost.** A quota lowered below what is deployed stops nothing now,
  and refuses those workloads' next deployment.
  - Mitigation: the decision and the interfaces name them when the quota is lowered.
- **A refused ephemeral deployment.** A developer whose workload asks for more than the template
  allows needs an administrator to change the template, or a smaller request.
  - Mitigation: the reason says which.

**Neutral**

- Several workloads in one environment share its quota, as they do today. The check makes that
  sharing visible at deploy instead of at scheduling.

### Confirmation

- **`ehos.yaml/v7`.** It is a frozen schema beside v1 to v6. The corpus test converts every v6
  file to v7 with no change of meaning (D-51).
- **The workload's pod spec.** With `needs.compute` of `cpu: 250m, memory: 1Gi`, the serving
  container, the migration and the seed carry those requests and the memory limit, and no CPU
  limit. Without it, they carry no `resources`, as today.
- **The check at deploy.** It refuses, before any `EhosDeployment` is written:
  - a deployment whose steady state with the room for one rollout does not fit the quota;
  - one whose memory is above the `LimitRange`'s `max`;
  - a promotion that does not fit production's quota.

  Each refusal is recorded and names the resource and whose quota it is (FM-21). One that fits
  is written.
- **An environment's own quota.**
  - It is set, changed and cleared through the console, the API and `ehosctl`, each recorded as
    `environment_quota.set`, and a refusal through any of them leaves the same row (P-4, FM-21).
  - It is refused above `environments.ceiling`. Lowered below what its deployed workloads need, it
    is taken, and the decision names those workloads.
  - The operator applies a spec within the ceiling. With the ceiling lowered under it, it applies
    the ceiling's values and reports the quota clamped, for a production and an ephemeral
    environment alike.
- **A lowered ceiling.** After the chart lowers a ceiling under an environment's quota, a
  deployment that fits the quota as set but not the ceiling is refused, and the reason names the
  ceiling.
- **One at a time.** Two deployments to one environment, each fitting alone and not together, are
  decided one after the other: one is written and the other refused.
- **Priority.** On a cluster, EHOS's own pods carry the higher `PriorityClass`, and a production
  workload's pod a higher one than an ephemeral one's.
- **On a cluster.** A workload asking for 1 GiB of memory runs with that request and limit in
  production after its quota is raised through EHOS. The namespace's `ResourceQuota` shows the new
  values.

## Pros and cons of the options

### How a workload says what it needs

- **`needs.compute`, `cpu` and `memory`.**
  - Good: two numbers, and the safe choice is made for the developer: no CPU limit, which only
    slows a workload, and memory that is never taken away below what was asked for. It is what the
    Kubernetes community recommends for most services.
  - Good: the word `compute` stays clear of EHOS's *resources* and resource bindings
    ([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md)).
  - Bad: no burst of memory, and no separate size for the migration.
- **Kubernetes' requests and limits.**
  - Good: everything Kubernetes can say, and familiar to anyone who knows it.
  - Bad: four to eight numbers where two do, and the easy mistakes come with it: a memory limit
    above the request, which the quota reserves only in part and the node may reclaim; a CPU limit
    that throttles a workload that has room.
- **Sizes the installation defines.**
  - Good: an administrator decides what "medium" means on this server, and a developer picks a
    word.
  - Bad: the same `ehos.yaml` means different things on different installations. The sizes become
    one more thing to manage, through all three interfaces, and a workload that needs 700 MiB still
    takes a whole size.
- **With replicas.**
  - Good: a workload can run two copies.
  - Bad: replicas open questions this record does not answer: a disruption budget, sessions
    across copies, a rollout of N copies against the quota. They are left to a key added later.

### Where a production environment's quota comes from

- **Its own, within a chart ceiling.**
  - Good: solves all three problems of #983. It reuses the template's shape, checks and form, and
    keeps the chart as the bound whoever runs the server sets.
  - Bad: one more place where production's limits live. A reader must look at the environment,
    then the chart.
- **Derived from the workloads.**
  - Good: nobody sets anything, and the quota always fits what is deployed.
  - Bad: the quota stops bounding anything, since every deployment would raise it. The real bound
    becomes the ceiling, and two environments cannot be told apart by an administrator's choice.
- **The chart only.**
  - Good: no new place.
  - Bad: leaves problems 2 and 3 of #983 as they are.

### When an ephemeral environment's quota is too small

- **A refusal.**
  - Good: the template keeps meaning what the administrator set, and six ephemeral environments
    stay within what a small server holds (D-98's third driver).
  - Bad: a developer may need an administrator to change the template.
- **Growth up to the ceiling.**
  - Good: the developer never waits for an administrator.
  - Bad: the template stops bounding anything. With the ceiling at production's quota by default,
    six environments that each grew to it can ask for more than an 8 GB server has.

### Who may change what a workload asks for

- **Whoever may deploy it.**
  - Good: no new step for a developer. The quota an administrator set already bounds what a
    request can take.
  - Bad: within the quota, one application's deployer can take room another application in the
    same environment would have used.
- **Whoever may register the application.**
  - Good: an administrator sees every change of size.
  - Bad: a size is not authority, as a host reached outside is. The quota already bounds it, and
    the extra step buys nothing the check at deploy does not.

### How a deployment is held to its environment's quota

- **The governance plane at deploy.**
  - Good: a refusal with a reason, recorded, before anything changes in the cluster.
  - Bad: it computes from its own rows, which can drift from the cluster.
- **Kubernetes alone.**
  - Good: nothing to build, and the cluster is the truth.
  - Bad: the failure is a stalled rollout and an event only `kubectl` shows, not a decision. That
    is the state #983 describes.

### When an administrator lowers a quota below what is deployed

- **Taken, naming what no longer fits.**
  - Good: the administrator keeps the last word (the first driver). A deployer who asked for much
    cannot hold a quota up.
  - Bad: the cost comes later, at those workloads' next deployment.
- **Refused.**
  - Good: no deployment is ever refused for a quota lowered under it.
  - Bad: a deployer decides when an administrator may narrow an environment.

### When the chart lowers a ceiling below what an environment was given

- **Applied.**
  - Good: lowering the ceiling relieves an overloaded server at once. Narrowing a quota stops no
    running pod.
  - Bad: an environment's quota can differ from what EHOS recorded for it, until someone sets it
    again. Its status says so.
- **Refused.**
  - Good: the namespace never holds what EHOS did not decide.
  - Bad: the ceiling, the lever of whoever runs the server, does nothing to environments made before
    it moved.

## More information

Decided under [#983](https://github.com/EmpoweredHouse/eh-os/issues/983).

Note, 12 November 2026: `ehos.yaml/v7` checks more than "a quantity of at most 20 characters, and
nothing more" (Decision outcome). Since step 1 of
[the plan](../plans/workload-compute-and-environment-quota.md)
([#1004](https://github.com/EmpoweredHouse/eh-os/issues/1004)), `memory` is a whole number of bytes
with a unit suffix, so a bare `1` is not taken for one byte, and at least 16Mi, below which a
container does not start, a floor its parser checks beside the schema; `cpu` is millicores or at
most three decimal places of a core. The governance plane and the operator hold the same rules.
How much is too much is still the environment's to say, and the decision does not change. The
user agreed on [#1055](https://github.com/EmpoweredHouse/eh-os/issues/1055#issuecomment-6826400901).

Related:

- [#637](https://github.com/EmpoweredHouse/eh-os/issues/637): production's limits are checked only
  by the chart. The governance plane now checks them as well, against `environments.ceiling`.
- [#624](https://github.com/EmpoweredHouse/eh-os/issues/624): nothing bounds what all environments
  together may use. Still open, and this record does not close it.

Revisit:

- when an application needs more than one replica;
- when a workload's memory needs a limit above its request;
- when a migration needs more than its workload;
- when the sum of all environments' quotas, not each one, must be bounded by the server.
