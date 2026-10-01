---
status: accepted
date: 2026-10-01
decision-makers: [Emil]
consulted: [D-28, D-53, D-55, D-58]
---

# D-65 · The operator keeps the last available workload in status and puts it back when a rollout stalls, and the governance plane polls its deployments' objects and moves their rows

Clarified by [D-67](0067-a-deployment-fails-and-its-object-is-left-alone-by-the-operator-s-stall-marker.md) for two of the poller's moves:
a deployment fails, and its object is left alone, by the generation the operator recorded stalled.

Clarifies [D-55](0055-operator-realises-environments-and-deployments.md), which is accepted and is
not rewritten. D-55 says what comes back and what the operator undoes. This record says where the
spec the operator puts back is kept, how the governance plane learns of a deployment's status, and
what it does with a deployment whose objects were not written as it decided.

## Context and problem statement

D-55 says that a rollout reported stalled makes "the operator put back the spec of the deployment
that was `active`", so that a failing migrate init container stops being restarted against
production ([D-53](0053-stage-5-deploys-to-production-without-a-trial.md)). It also says the
governance plane "watches its `EhosDeployment` objects" and moves a deployment to `active` or
`failed`. Building Stage 5's step 7, both turn out to need a choice D-55 does not make:

- **The operator has no previous spec to put back.** An `EhosDeployment` holds one spec, the latest
  decision's. The operator may change only its status and finalizers: its admission policy refuses
  any change to an EHOS object's spec, labels or annotations (D-55's permissions). A `Deployment`'s
  ReplicaSets remember earlier pod templates, but not the `Service`s, `Ingress`es and network rule
  made from the same spec.
- **Nothing reads status back yet.** The governance plane has no process that runs on its own. It
  writes objects within a decision and reads one back only to confirm a write that timed out. Three
  gaps from step 6's reviews wait on such a process: a deployment whose writer dies after the
  decision stays `pending` with its version in force; a write that timed out may land after a later
  deployment's and put the older spec back; and every query for the deployment in force reads the
  environment's whole history, since nothing marks an earlier one `superseded`.

Each reaches a person: a stalled rollout that is not undone keeps re-running a migration in
production, and a deployment left `pending` is shown as deploying for ever.

## Decision drivers

1. A stalled rollout is undone while EHOS's governance plane is stopped
   ([P-7](../TESTING.md#a1-the-nine-properties)): running applications do not depend on it.
2. The governance plane's record ends up saying what the cluster runs, whatever was missed: a lost
   event, a writer that died, a write that landed late.
3. The operator stays within D-55's permissions: it never changes an EHOS object's spec.
4. Several replicas of the governance plane may run at once, and none of them is special.
5. The least new machinery that does all of this, tested against a real API server.

## Considered options

For the spec put back:

1. **The operator keeps the last available workload in status**, and applies it again when the
   current one stalls.
2. **The governance plane writes the previous deployment's spec back** once it sees the stall.
3. **The operator rolls the `Deployment` back to its previous ReplicaSet**, as `kubectl rollout
   undo` does.

For how the governance plane learns status:

A. **One poller per governance node lists the `EhosDeployment` objects every 5 seconds.**
B. **A watch on `EhosDeployment` objects**, resumed by `resourceVersion`, with a periodic full list.

## Decision outcome

Chosen: **option 1 with option A**, the user's choices of 1 October 2026. The undoing stays in the
cluster, beside what it undoes, and works while EHOS is stopped; the governance plane compares the
whole picture every few seconds, so nothing it missed stays missed.

**What the operator reports.** On every pass, for the `EhosDeployment` it reconciles, the operator
reads the `Deployment` it made and that workload's pods, and writes into status:

- `image`: the digest the pods of the current pod template report in `imageID`, once every one of
  them reports the same;
- `Available`: `True` when the `Deployment` has rolled out the current pod template completely and
  every replica is available; `False` otherwise, with the `Deployment`'s reason;
- `Progressing`: `True` while that rollout goes on; `False` with the reason
  `ProgressDeadlineExceeded` when the `Deployment` reports its deadline exceeded, which D-55's
  `progressDeadlineSeconds: 180` makes three minutes;
- `deployment`: the id of the governance plane's deployment whose spec these describe. The spec
  gains that id (below), so status always says which decision it is about.

**What the operator keeps, and puts back.** Once `Available` is `True` with `image` equal to the
spec's digest, the operator copies the spec into `status.lastAvailable`. When the current spec's
rollout stalls, the operator:

- applies, in place of the workload made from the spec, the one made from `status.lastAvailable`:
  the `Deployment`, its `Service`s, its `Ingress`es and its network rule, as they were;
- records `status.stalled` with the spec's generation, and does not apply that generation again on
  later passes. A new spec, a later decision, clears it;
- with no `lastAvailable`, the application's first deployment there, scales the stalled
  `Deployment` to zero replicas, which stops its migrate init container.

`Progressing` stays `False` with `ProgressDeadlineExceeded` for that generation, and `Available`
and `image` describe what serves: the previous copy, with the previous digest.

**The spec carries its deployment.** The governance plane writes the deployment's id into
`EhosDeployment.spec.deployment`. Two decisions of the same application in the same environment,
with the same image and manifest, are then two specs, and a stalled one can be told from a later
attempt. The operator ignores the field when it builds the workload, so a new id alone starts no
rollout.

**How the governance plane learns status.** Each governance node runs one poller, which every
5 seconds lists the `EhosDeployment` objects in `ehos-system` (one request) and, for each
deployment still `pending` or `activating`, compares its row with its object:

- **`activating` to `active`**, when the object's `status.deployment` is the row's id,
  `Available` is `True` and `image` equals the recorded digest. Every earlier deployment of the
  application there still `pending`, `activating` or `active` becomes `superseded`, in the same
  update.
- **`activating` to `failed`**, when `status.deployment` is the row's id and `Progressing` is
  `False`, with the condition's reason and message as the failure.
- **A `pending` deployment older than 30 seconds** has lost its writer: the poller writes its
  objects as the decision would have, under the same object lock, unless a later deployment of the
  application there was decided, which makes it `superseded`.
- **An object whose `spec.deployment` is not the deployment in force** was overwritten by a write
  that landed late: the poller writes the deployment in force again.

Each move is one conditional `UPDATE` (`WHERE state = 'activating'`), so two nodes that see the
same status move a row once. The spec the decision wrote is kept on the deployment's row, so the
poller writes again exactly what was decided, never a spec rebuilt later. A move is broadcast on
`Ehos.PubSub`, and the console's pages showing deployments reload what changed.

**What is recorded.** As D-55 says, status is observation, not a decision: a move goes into the
deployment's row, with when it happened, and not into the audit record. A write the poller makes
again carries out a decision already recorded. The note in Stage 5's plan that a state change must
be recorded is corrected to this.

### Consequences

- Good, because a stalled rollout is undone by the operator alone, within its pass, whether or not
  EHOS answers.
- Good, because the poller closes step 6's three gaps with one comparison: a dead writer, a late
  write and the unbounded query for the deployment in force, which marking `superseded` bounds.
- Good, because a list every 5 seconds misses nothing a watch could, needs no resume logic, and is
  one request per node however many deployments there are. The console's own polling of
  environments ([#66](https://github.com/EmpoweredHouse/eh-os/issues/66)) can use the same poller
  later.
- Bad, because the operator's status grows by a copy of a spec, at most a few kilobytes, well
  within an object's size limit.
- Bad, because a stalled spec is not tried again until a new decision: deploying the same image
  again is a new decision with a new id, so it is.
- Bad, because a deployment moves up to 5 seconds after the cluster settles, and the console shows
  it then. Mitigated by the interval being a setting.
- Bad, because a first deployment that stalls is scaled to zero and nothing serves, which is what
  was serving before it.
- Neutral: the watch on the objects the operator made, which undoes a `kubectl` edit, is the
  operator's as D-55 says, and not settled here beyond its bound: an edit is undone within one
  pass, and the cluster test states the bound.

### Confirmation

- A cluster test deploys an image whose readiness never passes over one that serves: the
  deployment ends `failed` with `ProgressDeadlineExceeded`, the previous deployment stays `active`
  and its copy answers at the address throughout, and the stalled pod template is no longer
  applied. A first deployment that stalls ends with no replica (D-53's confirmation).
- A cluster test kills the governance plane's writer between the decision and the write: the
  deployment does not stay `pending`, and its objects appear within the poller's bound.
- Unit tests of the poller: each move, two nodes moving one row once, a late write put right.
- A cluster test edits the `Deployment`, a `Service`, an `Ingress` and the network rule with
  `kubectl`, and finds each undone within the bound it states (D-55).

## Pros and cons of the options

### 1. The operator keeps the last available workload in status

- Good, because it works while the governance plane is stopped.
- Good, because the whole workload goes back, not only the pod template.
- Bad, because status holds a copy of a spec, and the operator's pass grows a branch.

### 2. The governance plane writes the previous spec back

- Good, because the operator stays as it is.
- Bad, because nothing is undone while EHOS is stopped, and the migration keeps running meanwhile.
- Bad, because the governance plane writing an earlier spec looks like a decision nobody made.

### 3. The operator rolls the `Deployment` back to its previous ReplicaSet

- Good, because Kubernetes keeps the history itself.
- Bad, because a `Service`, an `Ingress` or the network rule the stalled spec changed stays changed.
- Bad, because the operator would need to read ReplicaSets, and a manual rollout pollutes the
  history it relies on.

### A. A poller listing every 5 seconds

- Good, because each pass compares everything, so a missed change is caught on the next.
- Good, because it is a few lines of a `GenServer` and one request, tested with the existing fake.
- Bad, because it reacts within seconds rather than at once.

### B. A watch

- Good, because a change is seen as it happens.
- Bad, because it needs resume by `resourceVersion`, a periodic full list to catch what a broken
  watch missed, and its own tests: the same comparison as A, with more around it.

## More information

- Stage 5's plan, step 7, builds this:
  [docs/plans/stage-5-first-deployment.md](../plans/stage-5-first-deployment.md).
- Revisit option B when the poller's request is measurable on the API server, or when a deployment
  must move faster than its interval.
- FM-12, reconciling objects no row names, stays deferred with
  [G-20](../ADR.md#g-20) ([D-58](0058-a-removed-environment-keeps-its-row-and-frees-its-name.md)).
