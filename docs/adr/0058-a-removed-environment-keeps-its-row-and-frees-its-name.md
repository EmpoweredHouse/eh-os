---
status: accepted
date: 2026-09-29
decision-makers: [Emil]
consulted: []
---

# D-58 · Removing an environment keeps its row for the record, is refused while anything names it, and frees its name once the cluster has removed it

Refines [D-55](0055-operator-realises-environments-and-deployments.md), which says the governance
plane refuses to remove an environment a deployment still names, and leaves open what removing it
means for the governance database.

## Context and problem statement

Stage 5's step 4 lets a person holding `ehos.environment.manage` create an environment in the
console and remove one. Creating is plain: a row in `environments` and an `EhosEnvironment` object,
which the operator realises as the namespace `ehos-env-<name>` (D-55). Removing is not, for three
reasons.

- **The record names it.** Every audit row scoped to an environment references its row, with
  `ON DELETE RESTRICT`, and the audit record is append-only ([D-39](0039-audit-record-of-platform-decisions.md)).
  A row that any decision was ever scoped to cannot be deleted, and should not be: the record
  would lose what it was about.
- **Other rows name it.** Role bindings and the version of a manifest in force are per environment
  ([D-31](0031-roles-and-the-union-credential.md), [D-32](0032-application-manifest.md)); step 5
  adds resource bindings ([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md)) and step 6
  deployments. Removing an environment under them would leave authority, data or a running
  workload pointing at nothing.
- **Its name is an address.** The name is the `EhosEnvironment`'s and the namespace's, part of
  every credential's audience `<application>/<environment>` ([D-33](0033-credential-format-and-keys.md))
  and of every application's host (D-55). Whether a removed name may be used again decides whether
  something issued for the old environment can reach the new one.

Stage 8 makes this frequent: ephemeral environments are created and removed by the dozen, often
under names that come back, such as a pull request's.

## Decision drivers

1. The audit record stays whole: every row keeps the environment it was about (D-39, FM-21).
2. Nothing is left pointing at an environment that no longer exists: no binding, no version in
   force, no deployment, no namespace.
3. Nothing issued for a removed environment is accepted by a later one of the same name.
4. A name can be used again, since ephemeral environments (Stage 8) are named after what they
   test.

## Considered options

1. **Delete the row**, after deleting or re-pointing what references it.
2. **Keep the row, marked removed, and never use its name again.**
3. **Keep the row, marked removed, and free its name once the cluster has removed the environment.**

## Decision outcome

Chosen option: **"Keep the row, marked removed, and free its name once the cluster has removed the
environment"**, because it keeps the record whole and still lets a name come back, and the only
thing that could cross from the old environment to the new one is a credential that lives ten
minutes.

- **Removing is a decision**, `environment.remove`, needing `ehos.environment.manage` on the
  platform and recorded allowed or refused, as creating is (`environment.create`).
- **It is refused while anything names the environment**: a role binding, a version in force, and
  from steps 5 and 6 a resource binding or a deployment. Each is removed first, by its own decision.
  So the environment is empty of authority and workloads when it goes.
- **The row stays**, with `removed_at` set, in the same transaction as the audit row. Lists,
  pickers and the checks that take an environment's name see only environments that are not
  removed. The audit record still shows the removed one, by its row.
- **The object goes.** In the same decision the governance plane deletes the `EhosEnvironment`. Its
  finalizer holds it until the operator has deleted the namespace, and with it everything inside
  (D-55). If the API server refuses or cannot be reached, the decision is refused and the row is not
  marked. The decision holds the environment's row while it asks, which a binding or an activation
  there waits for; it does not take the lock every binding takes, though a binding waiting here
  holds that lock, so other bindings wait as long.
- **A call that timed out is asked about.** A write the API server did not answer in time may have
  been made all the same. The governance plane then reads the object: an object in place, of the
  environment's type, allows a creation, and one being deleted, or gone, allows a removal. Anything
  else refuses the decision.
- **The name is free again once the object is gone.** Creating an environment is refused while a
  current environment has the name, or while an `EhosEnvironment` of that name is still being
  deleted, which lasts until the operator has deleted its namespace. An object of that name that is
  not being deleted is written over (below). The unique index on `name` covers only rows that are
  not removed.
- **Writing the objects of environments made before 0.3.0 is not a decision.**
  `Ehos.Release.write_environment_objects/0` writes the object each current row already decided,
  and records nothing: what it realises was recorded when the environment was created, or, for an
  environment made before the audit record, is what the installer made then.
- **Creating writes the object in the decision too.** The row and the audit row are inserted, then
  the `EhosEnvironment` is applied with server-side apply, all before the transaction commits. If
  the API server refuses, the transaction rolls back and the refusal is recorded. If the commit
  fails after the object was written, the object is orphaned: the operator realises it, and the
  next creation of that name applies over it.

### Consequences

- Good, because every audit row keeps the environment it was about, removed or not.
- Good, because an environment goes only when nothing names it, so no authority, data binding or
  workload is left behind.
- Good, because a name comes back, which Stage 8's ephemeral environments need.
- Bad, because a credential issued for `ledger/pr-42` shortly before its environment was removed is
  accepted by a new `pr-42`'s `ledger` for the rest of its ten minutes, with the capabilities its
  principal held in the old one. It can only have been issued while that principal still held a
  binding there, before the removal that needs every binding gone, and within those ten minutes the
  old namespace has to be deleted, the new environment created and the application deployed to it.
  Mitigation: none beyond the lifetime.
- Bad, because a removed environment's row stays forever, and every query that lists environments
  must leave it out. One function (`Ehos.Environments.list_environments/0`) does, and the others
  go through it or through a lookup by name that does the same.
- Bad, because removing a busy environment takes several decisions: unbind, remove the version in
  force, and later undeploy, before the environment itself. That is deliberate.
- Bad, because a commit that fails after the object was applied leaves an environment in the
  cluster that EHOS's database does not have. It changes no authority, and the next creation of
  the name takes it over; reconciling the two when the governance plane starts is FM-12's work,
  deferred with G-20.
- Bad, because a commit that fails after the object was deleted leaves the row current while the
  operator deletes the namespace. Nothing named the environment, so nothing ran there, and removing
  it again succeeds, since deleting an object that is gone is no error. The same follows when a
  timed-out deletion's confirming read times out too, or reaches the API server before the
  deletion does.
- Neutral: the audit record, not the console's list, is where a removed environment is seen.

### Confirmation

- Unit tests in `test/ehos`: removing an environment that a role binding or a version in force
  names is refused and recorded; removing an empty one marks it, deletes its object, and is
  recorded; a removed environment is in no list; creating a name held by a current environment, or
  whose object is still being deleted, is refused; creating it once the object is gone succeeds,
  and one whose object is left over writes it over.
- A cluster test: an `EhosEnvironment` deleted keeps its finalizer until `ehos-env-<name>` is gone,
  then disappears.

## Pros and cons of the options

### Delete the row

- Good, because the table holds only what exists.
- Bad, because the audit record's rows reference it and may not be changed (D-39): the delete is
  refused by the database, or the record loses what it was about.

### Keep the row and never use the name again

- Good, because nothing can ever be mistaken for the old environment.
- Bad, because a name removed by mistake, such as `production`, is gone for good, and ephemeral
  environments named after pull requests would need names that never repeat.
- Bad, because the ten minutes of a credential's life are the whole risk it removes.

### Keep the row and free the name once the cluster has removed it

- Good, because the record is whole and names come back.
- Bad, because a credential from the old environment may reach the new one for at most ten minutes,
  as above.

## More information

- The audit table's foreign keys: `priv/repo/migrations/20260925180000_create_audit_events.exs`.
- Revisit when credentials outlive ten minutes, or when an environment's name stops being part of
  its applications' addresses and audiences.
