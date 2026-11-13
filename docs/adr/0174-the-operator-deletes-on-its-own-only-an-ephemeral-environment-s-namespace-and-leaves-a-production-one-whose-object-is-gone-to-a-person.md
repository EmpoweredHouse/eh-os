---
status: accepted
date: 2026-11-13
decision-makers: [Emil]
consulted: []
---

# D-174 · The operator deletes on its own only an ephemeral environment's namespace, and leaves a production one whose object is gone to a person

*Amends [D-172](0172-the-operator-ties-an-environment-s-namespace-to-its-object-s-uid-and-deletes-a-namespace-whose-object-is-gone.md).*

## Context and problem statement

[D-172](0172-the-operator-ties-an-environment-s-namespace-to-its-object-s-uid-and-deletes-a-namespace-whose-object-is-gone.md)
has the operator delete a namespace whose `EhosEnvironment` is gone: on the object's deletion
event, and in a sweep by the leader every 30 seconds. A namespace's object is gone when none of
its name exists, or when the one that exists has another uid than the namespace's label. The
operator waits only for the deployments that may still run there.

That rule also meets a cluster restore
([#1550](https://github.com/EmpoweredHouse/eh-os/issues/1550)):

- A restore that brings namespaces back before the custom resources, which is Velero's usual
  order, leaves each namespace without its object for a while. The sweep deletes it.
- A restore or a re-creation of the `EhosEnvironment` objects gives them new uids, while the
  restored namespaces keep the old uid labels. The sweep deletes them too.

For an ephemeral environment that costs little: it is made to try a change, and it expires. For a
production environment it takes the application down, and its data's connections with it, until
a person makes the environment again.

EHOS has no restore procedure yet, and a procedure protects only when a person follows it.

## Decision drivers

- No order of restore can make the operator delete a production environment's namespace.
- An ephemeral environment removed while it is still being made leaves no namespace, which is
  D-172's purpose.
- The operator gets no new right, and the governance plane writes nothing new.
- What the operator does not delete, a person can find.

## Considered options

1. Only ephemeral: the operator labels each namespace with its environment's type when it makes
   it, and deletes on its own only a namespace labelled ephemeral.
2. A grace period: the operator deletes a namespace only once its object has been gone longer than
   a set time, counted in its memory.
3. A procedure only: the installation's documentation says to stop the operator during a restore.

## Decision outcome

Chosen option: **1, "only ephemeral"**, because it is the only option that protects production
from both cases of a restore, whatever a person does, at the cost of one label.

- The operator labels each namespace it makes with its environment's type,
  `ehos.empowered.house/environment-type`, `ephemeral` or `production`, from the object's spec,
  when it creates the namespace. An environment's type does not change, so the label stays true.
  The admission policy admits the label with one of these two values only.
- The deletion event and the sweep delete a namespace whose object is gone only when its type
  label is `ephemeral`. A namespace labelled `production`, or with no type label, is left, and the
  operator logs a warning that names it. Its environment, if an object of its name exists, reports
  that the namespace is not its own, as D-172 says.
- The operator's finalizer still holds a production environment's object while the operator
  deletes its namespace. A removal through EHOS goes that way, and is not changed.

### Consequences

- Good, because no restore, and no fault in the sweep, can delete a production environment's
  namespace.
- Good, because an ephemeral environment removed while it is still being made still leaves no
  namespace.
- Bad, because a production environment whose object went without the finalizer leaves its
  namespace for a person to delete. That happens on a deletion outside EHOS's own removal, which
  only an installation's administrator can make, and on a removal through EHOS while the operator
  is still making the namespace. A new environment of that name is not ready until the namespace
  is gone. The operator logs each such namespace, with its type, on every sweep, every 30 seconds.
  Mitigation: after a restore, which makes the objects again with new uids, an installation's
  administrator gives each production namespace its object's new uid label, and the operator takes
  it over while its applications keep running.
- Bad, because a namespace made before this record has no type label, so the operator leaves it.
  The ephemeral namespaces earlier versions left behind (#1058) need one manual deletion.
  Mitigation: the operator logs each one, and the changelog says how to find them.
- Neutral: an ephemeral environment's namespace is still deleted after a restore that brings it
  back without its object. An ephemeral environment is made again from its environment template.

### Confirmation

- `test/ehos/operator/environment_test.exs`: the namespace carries its environment's type.
- `test/ehos/operator/namespace_controller_test.exs`: the sweep deletes an ephemeral namespace
  whose object is gone, and leaves a production one and one with no type label, logging each.
- `test/ehos/operator/environment_controller_test.exs`: the deletion event leaves a production
  environment's namespace.
- `test/cluster/operator_access_test.exs`: the admission policy admits the type label with
  `ephemeral` or `production`, and refuses another value.

## Pros and cons of the options

### Only ephemeral

- Good, because it protects production from both cases, with no person in the loop.
- Bad, because a production namespace left without its object needs a person, and namespaces from
  before the label need one manual deletion.

### A grace period

- Good, because it needs no label, and a restore that ends within the period loses nothing.
- Bad, because it does not help when the objects come back with new uids, and the period is a
  guess: a long restore still loses its production namespaces.

### A procedure only

- Good, because it changes no code.
- Bad, because it protects only when a person follows it, and EHOS has no restore procedure yet.

## More information

Decided under [#1550](https://github.com/EmpoweredHouse/eh-os/issues/1550), where Emil chose
option 1.
