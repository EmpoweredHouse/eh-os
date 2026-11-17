---
status: accepted
date: 2026-11-17
decision-makers: [Emil]
consulted: [D-65, D-67, D-155, D-175, eh-os#1611]
---

# D-185 · A stall belongs to the decision, so the governance plane writes the service agreements and mapped domains that hold into a stalled object, and the operator takes `callers` from the spec when it puts one back

Narrows [D-67](0067-a-deployment-fails-and-its-object-is-left-alone-by-the-operator-s-stall-marker.md)
on one rule, "an object in that state is left alone", and
[D-65](0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md) on
what the operator puts back. Everything else in both stays in force.

## Context and problem statement

[D-175](0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)
lets an application reach a utility service only while a service agreement holds. The governance
plane writes the applications whose agreement holds into the service's `EhosDeployment` as
`spec.callers`, and the operator writes the NetworkPolicy `ehos-callers-<service>` from them. A
person withdraws an agreement to cut an application off.

[#1611](https://github.com/EmpoweredHouse/eh-os/issues/1611) found that a withdrawal does not take
effect while the service's rollout is stalled, in two orders:

1. **Withdrawn while stalled.** D-67 leaves an object alone while `status.stalled` equals its
   `metadata.generation`. The poller therefore never writes the new `callers`: writing any spec
   moves the generation on, the marker no longer matches, and the operator rolls out the stalled
   spec again, which undoes its restore.
2. **Withdrawn during a rollout that stalls later.** The withdrawal reaches the spec and the rule
   at once. Then the rollout stalls, and the operator builds the workload from
   `status.lastAvailable` (D-65). It takes `egress` and `domains` from the spec (D-135, D-155), but
   `callers` from the spec it puts back, which still names the withdrawn application. The rule
   admits it again.

A mapped domain moved while an object is stalled waits the same way (D-155), though that is no
security gap.

## Decision drivers

1. A withdrawn service agreement stops admitting its application within one pass of the poller and
   one of the operator, whatever the service's rollout does.
2. The operator alone decides that a rollout stalled and what it puts back (D-65, D-67 driver 1). A
   stalled decision is never rolled out again.
3. What a decision carries (image, entries, data, `egress`) comes from the decision; what the
   governance plane adds to it (mapped domains, service agreements) is what holds now.
4. One small, explicit change to the definition rather than an inference from several status fields.

## Considered options

1. **The stall belongs to the decision.** The operator records the stalled decision's id,
   `status.stalledDeployment`, with `status.stalled`, and treats a spec that carries that decision
   as stalled whatever its generation. The governance plane may then write a stalled object again
   when it carries the same decision with other mapped domains or service agreements. When it puts
   a spec back, the operator takes `callers` from the spec, as it takes `domains`.
2. **Infer the carried stall from the status as it is.** No new field: a new generation is stalled
   when `status.deployment` names the spec's decision and `Progressing` is `False` with
   `ProgressDeadlineExceeded` at `status.stalled`'s generation.
3. **Overlay only.** The operator takes `callers` from the spec when it puts one back (order 2); the
   poller still leaves a stalled object alone (order 1 stays open until the next decision).
4. **Write the callers outside the spec**, in an annotation or an object of their own, which the
   operator reads beside the spec and which moves no generation.

## Decision outcome

Chosen option: **1**, because it closes both orders and states the rule the code already assumes: a
new decision always has a new id, and an object only ever carries one decision's spec with what the
governance plane adds to it.

- **The operator** (`Ehos.Operator.Rollout`): a spec is stalled when `status.stalled` equals its
  generation, or `status.stalledDeployment` equals its `spec.deployment`. Recording a stall
  records both. A pass that finds the stall carried to a new generation records it again, so
  `status.stalled` equals the generation again after one pass, and an object stalled before this
  version gets `stalledDeployment` on its next pass.
- **When it puts a spec back**, the operator takes `callers` from the spec. The restored workload
  keeps its own `calls`: they are in its pod template, and changing them would roll out the spec
  it put back; the service's rule, not the caller's address, is what admits.
- **The governance plane** (`Ehos.Deployments.Realisation`): it reads a stall as the operator does.
  When a stalled object does not carry the mapped domains and service agreements that hold now for
  its own decision, the poller writes that decision's spec again with them, under the object's
  lock, while the object, read again under the lock, still carries that decision. It writes only
  once the operator has named the stalled decision in `stalledDeployment`: before that, a write
  would move the generation past the only mark the operator has, and the stalled decision would
  roll out again. It never writes a decision made before the stalled one over it, as D-67 says. A
  stalled decision older than the one in force landed late over it, after its own write timed out,
  and the one in force is written again over it.

### Consequences

- Good, because a withdrawal admits nobody once the poller and the operator have each passed, in
  both orders, while a service stays stalled.
- Good, because an agreement given and a domain mapped while stalled reach the cluster too.
- Good, because D-67's other rule stands: a deployment fails by the marker, and another decision's
  spec is never written over a stall.
- Bad, because the definition gains a status field, and both sides depend on it. The definition and
  both sides are in this repository, and unit tests on both sides name the field.
- Bad, because between the poller's write and the operator's next pass `status.stalled` names the
  old generation. Both sides read `stalledDeployment` too, so neither reads the object as unstalled
  in that window.
- Bad, because a stall recorded for a rewrite of a deployment that was available, a restart whose
  `Deployment` still reports its deadline exceeded, now holds for every later generation of that
  decision until the next decision, where before the next generation was rolled out again.
- Neutral: a restored caller keeps its address to a service whose agreement was withdrawn; its
  connections are refused by the service's rule.

### Confirmation

- Unit tests in `test/ehos/operator/rollout_test.exs`: a new generation of the stalled decision is
  still put back and its stall recorded again; a later decision is rolled out.
- A unit test of the operator's restore: the rule `ehos-callers-<service>` names the spec's
  callers, not those of the spec put back.
- Unit tests in `test/ehos/services/agreements_test.exs`, "the cluster": a stalled object whose
  callers differ is written again with its own decision, also when a later decision failed at its
  write; not when another write replaced it, nor before the operator named the decision; and the
  decision in force is written over an older stalled one that landed late.
- No cluster test: a service agreement holds only where a promotion deploys, and a version whose
  rollout stalls cannot be promoted.

## Pros and cons of the options

### 1. The stall belongs to the decision

- Good, because it closes both orders with one rule both sides read.
- Bad, because it adds a field to the definition (driver 4 accepts one).

### 2. Infer the carried stall

- Good, because the definition does not change.
- Bad, because it depends on three fields agreeing, one of them a condition's
  `observedGeneration`, and a restart that did not progress writes the same reason; a later change
  to the conditions could silently undo it.

### 3. Overlay only

- Good, because it is a one-line change in the operator.
- Bad, because a withdrawal made while stalled still admits the application until the next
  decision, which can be days.

### 4. Write the callers outside the spec

- Good, because no generation moves, so no stall is touched.
- Bad, because the definition's validation of `callers` and the spec as the one thing the operator
  acts on (D-55) are both given up, for a second channel the removal and the poller must also keep.

## More information

Decided under [#1611](https://github.com/EmpoweredHouse/eh-os/issues/1611).

Revisit if a decision's id is ever written with another image, entries or data, or if the operator
ever acts on a stall without recording it.
