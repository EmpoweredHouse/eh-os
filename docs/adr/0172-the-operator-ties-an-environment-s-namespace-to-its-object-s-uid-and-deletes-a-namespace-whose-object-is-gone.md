---
status: accepted
date: 2026-11-12
decision-makers: [Emil]
consulted: []
---

# D-172 · The operator ties an environment's namespace to its object's uid, and deletes a namespace whose object is gone

*Amended by [D-174](0174-the-operator-deletes-on-its-own-only-an-ephemeral-environment-s-namespace-and-leaves-a-production-one-whose-object-is-gone-to-a-person.md) (accepted, 13 November 2026):* the deletion event
and the sweep delete a namespace whose object is gone only when it is labelled as an ephemeral
environment's. A production environment's, or one made before that label, is left for a person.

## Context and problem statement

[D-55](0055-operator-realises-environments-and-deployments.md) has the operator realise an
`EhosEnvironment` as a namespace it creates and labels. An owner reference cannot point from a
cluster-scoped namespace to a namespaced object, so D-55 uses the operator's finalizer instead:
the object stays until the operator has deleted the namespace. Only the finalizer ties the
namespace to its object. The operator's labels name the environment, not the object.

On 28 October 2026 `test/cluster/compute_test.exs` removed an ephemeral environment about 300 ms
after it made it ([#1058](https://github.com/EmpoweredHouse/eh-os/issues/1058)). The operator's
`:add` pass made the namespace, the `RoleBinding` and the contents. The object was gone before the
pass wrote its status, and only one `:modify` came between `:add` and `:delete`. So nothing held
the object when it was deleted. The namespace stayed `Active`, empty, with nothing left to delete
it. The log does not show how the object lost its hold. Watch events run one after another, and
`Ehos.Operator.OneAtATime` allows one pass at a time for each object on a node. That leaves an
operator process with a `Taken` of its own as a possible cause, but nothing shows it.

Two properties of the code let a namespace stay behind, whatever the order of events:

- a pass makes the namespace from a read it took at its start, and nothing checks that the object
  still exists and is still held when the create lands;
- once the object is gone, nothing looks at its namespace again. A `:delete` event does nothing,
  and periodic reconciliation lists only objects that exist. `Environment.ours?/2` compares labels
  that name the environment, so a later environment of the same name takes the namespace over.

This record decides how a namespace is tied to its object, and what deletes a namespace whose
object is gone. It amends D-55's "Deletion" paragraph and keeps the purpose of
[D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)'s
rule that a namespace waits for the deployments that name its environment: a deployment still
being removed may run its reclaim Job there.

## Decision drivers

- No order of events leaves a namespace with no object: not a removal during the first pass, not a
  missed watch event, not a crash in the middle of a pass, not a second operator process.
- An environment never takes over a namespace that an earlier object of its name left behind.
- The governance plane writes only EHOS objects and their spec (D-55,
  [D-90](0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)).
  The operator's mechanism stays the operator's.
- The operator deletes only a namespace it made (D-55's admission policy). It gets no new right.
- D-100 holds: a deployment there that is still being removed may run its reclaim Job in the
  namespace, so the namespace waits for it.

## Considered options

1. The governance plane creates the object with the operator's finalizer already on it.
2. The operator reads the object again after it creates the namespace, and deletes the namespace if
   the object is gone.
3. The operator labels the namespace with the object's uid, and deletes a namespace whose object
   of that uid is gone: on the object's `:delete` event, and in a periodic sweep by the leader.

## Decision outcome

Chosen option: **3, "uid label, `:delete` event and sweep"**, because only this option closes every
order of events. It does that with one label and one more right that the operator already has
(listing namespaces), and nothing changes in the governance plane.

- **The label.** The operator labels each namespace it makes with the uid of the `EhosEnvironment`
  it makes the namespace for (`ehos.empowered.house/environment-uid`). It sets the label at create
  time, so D-55's "created once and never changed" stays true. The admission policy adds this label
  to the ones the operator may set on a namespace.
- **Whose namespace it is.** A namespace is an environment's when it has the operator's labels for
  that environment and, if it has a uid label, the uid of that environment's object. A namespace
  that an earlier object of the same name left behind is not taken over. The environment reports
  `Ready: False` until that namespace is gone. A namespace made before this record has no uid
  label, so the name decides, as before.
- **The `:delete` event.** When an `EhosEnvironment` is deleted, the operator looks at the namespace
  with its name. If the operator made it and its uid label is the deleted object's, the operator
  removes the environment's addresses
  ([D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)),
  then deletes the namespace. While a deployment still names the environment, the event does
  nothing and leaves the namespace to the sweep.
- **The sweep.** Every 30 seconds, the leader lists the namespaces it labels as an environment's.
  It deletes each one whose `EhosEnvironment` of that name, and of that uid where the label gives
  one, no longer exists. It does the same steps as the event, the wait for deployments included.
  Only the replica that holds the lease sweeps.
- **Which deployments it waits for.** A deployment goes only into the namespace of its
  environment's object of today, by its uid. So when a later object of the name exists, the
  namespace an earlier one left waits only for the deployments made before that later object: the
  later object's deployments never run there, and waiting for them would keep the namespace for
  good. A namespace is deleted with its uid as a precondition, so one read before a later
  namespace of the same name was made is never the one deleted.

### Consequences

- Good, because a namespace with no object is deleted within one sweep, whatever left it: a
  removal during the first pass, a missed event, a crash, or a second operator process.
- Good, because the namespaces #1058 already left behind are deleted too. They have no uid label,
  so the name matches them, and only where no object of that name exists.
- Good, because the name of an environment that was just removed cannot take over its predecessor's
  namespace. Before, it inherited whatever was left there.
- Bad, because the operator now deletes namespaces without an object asking it to. A fault in the
  sweep could delete a live environment's namespace. Mitigation: the sweep reads the object by name
  each time, and deletes nothing when the object exists, when the read fails, or when the namespace
  does not have the operator's labels. The admission policy still refuses to let it delete a
  namespace it did not make.
- Bad, because the sweep adds one list of namespaces every 30 seconds. That is the same order of
  load as the periodic reconciliation that already lists every EHOS object.
- Neutral: the finalizer stays. It still holds the object while the operator tears down the
  namespace, which is what most removals go through. The event and the sweep cover what the
  finalizer cannot.

### Confirmation

- `test/ehos/operator/environment_controller_test.exs`: an `:add`, then a `:delete` of the same
  object, deletes the namespace with that object's uid label and its addresses. A namespace with
  another uid, or with a deployment that still names the environment, is left. `ours?` does not
  accept a namespace with another object's uid. This test fails before this record.
- A test of the sweep: it deletes a namespace with no object, keeps one whose object has the same
  uid, deletes one whose object has another uid, and leaves one that a deployment names or whose
  object cannot be read.
- `test/cluster/environment_test.exs`: an environment removed straight after it is made leaves no
  namespace. `test/cluster/compute_test.exs` removes its first environment as soon as its
  deployment is refused, without waiting for `Ready`.
- `test/cluster/operator_access_test.exs`: the admission policy accepts the uid label on a namespace
  the operator creates, and still refuses any other label.

## Pros and cons of the options

### The governance plane creates the object with the finalizer

- Good, because the object never exists without the finalizer, so only the operator's teardown can
  let it go. That is the gap the log of #1058 points to.
- Good, because it is a small change: one field in `Ehos.Environments.ClusterImpl.apply_environment/1`.
- Bad, because it does not help when something else removes the finalizer, such as a second
  operator process, a person with `kubectl`, or a crash between steps.
- Bad, because the governance plane would then write part of the operator's mechanism, against
  D-55's split. Its field manager would own a finalizer that the operator removes.
- Bad, because a later environment of the same name would still take over a namespace that was
  left behind.

### The operator reads the object again after it creates the namespace

- Good, because it is local to the operator's pass, with no new label and no new pass.
- Bad, because the window gets smaller but stays open: the object can go right after the second
  read.
- Bad, because a missed event or a crash still leaves a namespace with no object, and nothing finds
  it later.

### uid label, `:delete` event and sweep

- Good, because it closes every order of events listed in the drivers.
- Good, because it ties the namespace to one object, not to a name that can be reused.
- Bad, because the operator gets a pass that deletes without an object asking it to (see
  Consequences for the mitigation).
- Bad, because it is the largest of the three changes: a label, a policy line, an event path, a
  sweep and their tests.

## More information

Decided under [#1058](https://github.com/EmpoweredHouse/eh-os/issues/1058), whose plan comment
cites the code and the log.

Revisit when Kubernetes lets a cluster-scoped object have a namespaced owner. Garbage collection
would then do what the sweep does.
