---
status: accepted
date: 2026-10-01
decision-makers: [Emil]
consulted: [D-65, Ehos.Operator.Rollout as merged in PR #106, the pre-PR review of PR #110]
---

# D-67 · The governance plane fails a deployment, and leaves its object alone, by the generation the operator recorded stalled, not by `Progressing` alone or by the order of deployments

Clarifies [D-65](0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md)
on two of the poller's moves, as Stage 5's step 7b builds them. D-65 stays in force for everything
else.

## Context and problem statement

D-65 says how the governance plane learns a deployment's status. Two of its sentences, read as
written, do something D-65 itself rules out:

- **"`activating` to `failed`, when `status.deployment` is the row's id and `Progressing` is
  `False`."** The operator reports `Progressing` `False` in more cases than the stall it acts on
  ([`Ehos.Operator.Rollout`](../../lib/ehos/operator/rollout.ex)):
  - Kubernetes' own reasons, such as `ReplicaSetCreateError` while a quota or a webhook refuses a
    ReplicaSet for a while. Kubernetes retries these.
  - A restart of a spec that was available already. Its rollout did not progress, but nothing is
    put back for it.

  Failing such a deployment ends a rollout that would finish. Worse, the next rule then writes the
  previous spec back: the governance plane undoing a rollout, which D-65's option 2 was rejected
  for.
- **"An object whose `spec.deployment` is not the deployment in force … the poller writes the
  deployment in force again."** After a later deployment's rollout stalls, the object carries that
  deployment's spec, and the operator has acted on it: it applied `status.lastAvailable` in its
  place, or scaled the workload to zero when the last available spec has other data, as one
  without a database before one that adds it. Writing the spec in force over that object undoes
  the operator's choice. When the spec in force has no `data` and the object has, the definition
  refuses the write ("spec.data does not move once given"), so every pass on every node takes the
  object's lock and asks again, for ever.

The review of the first fix found the other side. Writing again only over an *earlier*
deployment's spec misses a later deployment that EHOS failed itself: a write that timed out, not
confirmed by reading it back, which landed after all and which the operator rolls out. The cluster
then serves it while EHOS shows it `failed` and the one before it `active`, until the next decision.

## Decision drivers

1. The operator alone decides that a rollout stalled and what is put back (D-65, decision drivers
   1 and 3). The governance plane never overrides that.
2. The governance plane's record ends up saying what the cluster runs, whatever write landed late.
3. Nothing is retried for ever against a refusal that cannot change.
4. No new field in the definition: what the operator writes in 7a already says enough.

## Considered options

1. **The operator's stall marker.** The operator records the generation whose rollout stalled
   (`status.stalled`) in the same status write as the conditions, and acts on exactly that
   generation. A deployment fails when `Progressing` is `False` and
   `status.stalled == metadata.generation`. An object in that state is left alone, and any other
   object carrying another deployment's spec is written again.
2. **D-65 as written**: any `Progressing` `False` fails, any other spec on the object is written
   over. This is what step 7b first built.
3. **The order of deployments**: fail on `ProgressDeadlineExceeded` alone, and write again only
   over the spec of a deployment decided before the one in force. This was the first round's fix.

## Decision outcome

Chosen: **option 1**, the user's choice of 1 October 2026 on PR #110. The operator already says
which generation it is acting on, so the governance plane asks it rather than guessing from the
reason or from the order of deployments.

- **`activating` to `failed`**: `status.deployment` is the row's id, `Progressing` is `False`, and
  `status.stalled` equals the object's `metadata.generation`. The failure is the condition's
  reason and message. `Progressing` `False` without the marker leaves the deployment `activating`,
  or moves it to `active` once `Available` is `True` with its digest. This is still checked before
  `active`, as D-65 says.
- **An object overwritten by a late write**: when the object's `spec.deployment` is not the id of
  the deployment in force, the poller writes the one in force again, under the object's lock,
  unless `status.stalled` equals the object's `metadata.generation`. This covers an earlier
  deployment's spec, a later one's that failed at its write, and an id no deployment has. Once the
  governance plane writes a new spec, the generation moves on and the marker no longer matches.

### Consequences

- Good, because a rollout Kubernetes retries is not failed, and a restart of a serving spec does
  not fail a deployment that serves.
- Good, because what the operator put back, or scaled to zero, stays as it made it, and no pass
  retries a write the definition refuses.
- Good, because a late write is put right whichever deployment it came from.
- Good, because an object in the operator's hands costs a pass no lock and no query.
- Bad, because both rules now depend on the operator writing `status.stalled` and the conditions
  in one status write. They do (`Rollout.next/2` and `status/5`, one `ApplyStatus` per pass), and
  a change there must keep it so.
- Bad, because a deployment whose predecessor cannot be put back stays `active` in the record while
  its workload is scaled to zero. That is
  [#108](https://github.com/EmpoweredHouse/eh-os/issues/108), for the operator and D-65 to settle.
- Neutral: a stalled generation is never written over until the next decision, which D-65 already
  says of the operator.

### Confirmation

- Unit tests in `test/ehos/deployment_status_test.exs`:
  - a stall with the marker fails the deployment, including a restored spec `Available` under its
    id;
  - `Progressing` `False` for `ReplicaSetCreateError` leaves it `activating`;
  - a restart that did not progress, `Available` with its digest, makes it `active`;
  - an object carrying a later deployment's stalled spec is not written again;
  - one carrying a later deployment's spec that failed at its write, an earlier one's, or an
    unknown id is written again.
- The cluster test `test/cluster/deployment_status_test.exs`: a deployment whose readiness never
  answers ends `failed` against the real operator, and the previous copy stays `active` and
  answers.

## Pros and cons of the options

### 1. The operator's stall marker

- Good, because it reads the operator's own decision, which drivers 1 and 2 need.
- Bad, because it couples the governance plane to a status field the operator could rename. The
  definition and both sides are in this repository, and the unit tests name the field.

### 2. D-65 as written

- Good, because it is one comparison each.
- Bad, because it fails rollouts Kubernetes retries, and then writes the previous spec back.
- Bad, because it writes over the operator's restore, and retries for ever a write the definition
  refuses.

### 3. The order of deployments

- Good, because it needs nothing from the operator but the reason.
- Bad, because a later deployment that failed at its write, then landed, is served while the
  record says otherwise.
- Bad, because a restart that stalls with `ProgressDeadlineExceeded` still fails a serving
  deployment.

## More information

- Built in Stage 5's step 7b,
  [docs/plans/stage-5-first-deployment.md](../plans/stage-5-first-deployment.md), PR #110.
- `Ehos.Deployments.reconcile/2` implements both rules (`stalled?/1`, `put_right/2`).
- Revisit if the operator ever acts on a stall without recording it, or records one it does not
  act on.
