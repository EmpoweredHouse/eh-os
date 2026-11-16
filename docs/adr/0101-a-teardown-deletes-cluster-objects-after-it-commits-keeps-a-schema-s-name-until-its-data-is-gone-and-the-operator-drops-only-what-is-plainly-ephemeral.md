---
status: accepted
date: 2026-10-14
decision-makers: [Emil]
consulted: []
---

# D-101 · A teardown deletes cluster objects after it commits, keeps a schema's name until its data is gone, and the operator drops only what is plainly ephemeral

*Amended by [D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md) (accepted, 16 November 2026, not built yet):* on a resource outside the installation, what a removal drops is held by the Job's own code, which drops only a role it marked when it made it. Admission reads no label there.

## Context and problem statement

[D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)
takes an ephemeral environment down in one decision. Its deployments are withdrawn, what names the
environment is deleted, the resource bindings among it, and each `EhosDeployment` is deleted
before `removed_at` is set. When such a deployment goes, the operator drops its data: a Job drops
the schema, then the schema's entry is removed from the `apps` `Database`, then both roles. It
refuses only when the `EhosEnvironment` of that name says `production`.

Two reviews of the implementation (#468, branch `stage-8/01c-teardown`) found that this order
loses the very guarantees D-100 sets out to give:

- **A schema's name could be taken while its data was being dropped.** `ehos_<app>_<env>` writes
  `-` as `_` ([D-63](0063-schema-names-carry-ehos-and-fit-when-chosen.md)), so app `a` in `b-c`
  and app `a-b` in `c` both name `ehos_a_b_c`. The resource binding is what reserves a schema's
  name ([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md)). Deleting it in the
  teardown, before the operator had dropped anything, let another binding, production's included,
  claim the name, adopt the schema, and then lose it to the reclaim.
- **Data could be dropped for a decision that did not happen.** The `EhosDeployment`s were
  deleted inside the decision's transaction. A rollback after a delete leaves the transaction
  undone and the finalizer already dropping.
- **A reclaim could be repeated forever.** After the roles were dropped, a failed later step
  recreated the Job, which could no longer log in.
- **"Not production" is not "ephemeral".** An `EhosEnvironment` that is missing, or that has no
  type, was treated as one whose data may go. Nothing in the admission policy tied a role's
  `delete` reclaim policy to an ephemeral environment.

This record amends D-100 to the order the implementation now follows. D-100's decision stands:
an ephemeral environment is taken down whole and its data dropped, production's never.

## Decision drivers

- Production's data is never dropped by EHOS, whatever the governance plane writes (D-100, rule 2).
- Data is dropped only for a decision that committed.
- A schema's name is never free while its data exists.
- Every step can be repeated after an interruption and ends, or says why it cannot.

## Considered options

1. Keep D-100's order, and close each hole where it shows.
2. Split the teardown into the decision, which only touches rows, and what follows it on the
   cluster. Keep the bindings as the schema's reservation until no object names the schema. Let
   the operator drop data only on positive evidence.

## Decision outcome

Chosen option: **2**, because each hole in option 1 comes from the same order: what reserves the
data, and what drops it, were both acted on before the decision was final.

**The decision.** In its transaction, under the environment's row, the teardown:

- withdraws the deployments that may be in force;
- deletes the versions in force, the role bindings and the agreements scoped to the environment;
- **keeps the resource bindings**, whose schemas the details name;
- deletes the `EhosEnvironment` and sets `removed_at`, as before.

It deletes no `EhosDeployment`.

**After it commits.**

- `Ehos.Environments` deletes the object of each of the environment's deployments, whatever its
  state: one that failed wrote an object too, and nothing else would delete it. A refusal is
  logged; the decision stands.
- Each pass of the deployment poller calls `Ehos.Environments.settle_teardowns/2` with the
  objects it listed and when it listed them. It deletes any object, not being deleted, whose spec
  names a deployment of a removed environment: one whose deletion was refused, or one the writer
  wrote after the teardown. An object is matched by the deployment its spec names, never by its
  name: an environment's name comes back once it is removed, and the same application deployed in
  a new environment of that name writes an object of the same name.
- The same pass deletes a removed environment's resource bindings once no listed object names their
  schema, and only for an environment removed a minute or more before the listing. A write that
  passed its check before the teardown committed has landed by then, so its object is in the
  listing. Until then the binding keeps the name, and no other binding can claim it.
- Every `EhosDeployment` carries the label `ehos.empowered.house/schema`, naming its schema.

**The operator**, when a deployment whose spec asks `reclaim: delete` is deleted:

1. drops nothing unless the `EhosEnvironment` of that name exists and says `type: ephemeral`. One
   that is production, has no type, or is not found keeps its data, and the finalizer is released;
2. drops nothing while another `EhosDeployment` that is not being deleted carries the same schema
   label. It holds the finalizer (`SchemaShared`) and tries again;
3. changes nothing while a role object still there is not this binding's, by its labels, or was
   not made labelled to be dropped (`RoleKept`);
4. removes the schema's entry from the `apps` `Database`, so CloudNativePG does not make the
   schema again;
5. runs the reclaim Job, unless both roles' objects are already gone. They go only after the Job
   succeeded, and without their passwords it could not log in;
6. sets each role's reclaim policy to `delete`, deletes its object, and waits until CloudNativePG
   has dropped the role and let the object go;
7. deletes the roles' passwords in `ehos-data`.

**The role says it may be dropped.** A `DatabaseRole` made for a binding whose spec asks
`reclaim: delete` carries the label `ehos.empowered.house/reclaim: delete` from its creation. The
admission policy lets the operator set `databaseRoleReclaimPolicy: delete` only on a role that
carries that label, and carried it before the update. The label never changes on an update, so a
production role cannot be given it later. The operator may delete a role's object only once it
carries the label and is set to `delete`, so a kept role's object cannot be deleted and made
again, labelled, for the same PostgreSQL role, which CloudNativePG would adopt by name. The
governance plane writes `reclaim: delete` only in an ephemeral environment that belongs to an
application.

### Consequences

- Good, because nothing on the cluster changes for a decision that rolled back. A teardown that
  commits always finishes, by the next passes if not at once.
- Good, because a schema's name stays reserved until its data is gone, so production cannot adopt
  a schema that is being dropped.
- Good, because production's data is now protected in three places: the governance plane never
  asks to drop it, the operator needs an environment that says it is ephemeral and roles made to
  be dropped, and the admission policy refuses `delete` on a role that was not made labelled. The
  last guards roles that already exist. It cannot tell a new production role from an ephemeral
  one, since a role's object does not say its environment's type, so it does not stop an
  operator that labels a new production role.
- Bad, because a removed environment's resource bindings outlive it. Until no object names the
  schema, a list of bindings shows them. They name a removed environment and nothing can use them.
- Bad, because an environment deleted by hand before its deployments (no `EhosEnvironment` left)
  keeps its data, which then needs a person. D-100 dropped it. Losing production data by mistake is
  worse than keeping test data by mistake.
- Neutral: two deployments whose schemas collide share the role objects, which carry the labels
  of the binding that made them. The other's reclaim finds a role that is not its own, or not
  made to be dropped, and keeps the data. So a production schema is never dropped by an ephemeral
  deployment that collides with it, even after production's deployment goes. The collision is
  itself refused at binding by D-63's `schema_taken`, and by the unique index on
  `resource_bindings.schema`, so this needs a binding made before those checks.
- Bad, because the labels the operator relies on (`ehos.empowered.house/schema` on an
  `EhosDeployment`, `ehos.empowered.house/reclaim` on a role) are written only from this version
  on. An object written earlier has neither until it is written again. That is harmless: such a
  deployment never asks `reclaim: delete`, and the guard against a shared schema is a second one
  behind the unique index on `resource_bindings.schema`.
- Neutral: a reclaim Job that keeps failing is still run again on each pass, with no backoff
  (#480). An environment's type can still be changed on its object (#482), which drops nothing
  alone, since a deployment's `reclaim` cannot change.

### Confirmation

- `test/ehos/environments/teardown_test.exs`:
  - the decision deletes no object;
  - the object is deleted outside the transaction;
  - a refused object deletion leaves the decision standing;
  - the object a failed deployment wrote is deleted;
  - `settle_teardowns/2` deletes a leftover object but not one being deleted, never the object of
    a deployment in a new environment of the same name, keeps a binding while an object names its
    schema or within a minute of the teardown, and never touches a binding of an environment that
    is not removed.
- `test/ehos/operator/deployment_controller_test.exs`, "a deleted deployment that asks its data
  dropped (D-100)":
  - the entry is removed before the Job;
  - the roles are deleted and waited on;
  - the Job is skipped once both roles' objects are gone;
  - nothing changes while a role is another binding's or was not made to be dropped;
  - the data is kept in an environment that is production, has no type, or is not found;
  - a schema another deployment names is kept;
  - a listing that fails holds the finalizer.
- `test/cluster/operator_data_access_test.exs`, "drops with its object only a role made labelled
  to be reclaimed": on the cluster, the admission policy admits `delete` on a labelled role only,
  refuses adding or removing the label, and admits deleting a role's object only once it is
  labelled and set to `delete`.
- `test/cluster/teardown_test.exs`: the schema, both roles and their passwords are gone after the
  teardown, and a production environment's are kept.

## Pros and cons of the options

### Option 1: keep D-100's order and patch each hole

- Good, because D-100's text stays as written.
- Bad, because deleting the bindings in the transaction leaves the schema's name free while its
  data exists. No check at claim time can tell that a schema is being dropped.
- Bad, because cluster deletes in a transaction cannot be rolled back, whatever is patched around
  them.

### Option 2: decide on rows, act on the cluster after, reserve until gone

- Good, because each failure the review found is closed by the order itself, not by a check.
- Bad, because the teardown is finished by passes after the decision, which a reader must know to
  look for: `settle_teardowns/2`, the operator's finalizer.

## More information

Decided under #468. It amends
[D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md).
The two reviews and what each found are on #468.

Follow-ups left by the same reviews: #479 (the Expirer's refused rows on extra nodes), #480 (a
failed reclaim Job's backoff), #481 (`name_free` listing every object), #482 (an environment's
type unchangeable).

Revisit when a non-production environment that is not ephemeral is introduced. Its data should be
kept like production's, which this record already gives it.
