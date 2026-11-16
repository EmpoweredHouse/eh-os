---
status: superseded by D-171
date: 2026-10-28
decision-makers: [Emil]
consulted: [D-54, D-55, D-116, D-149, "#1073", CloudNativePG 1.30.1's DatabaseRole, PostgreSQL 18's CREATEROLE]
---

# D-150 · The operator makes each instance's managing role through CloudNativePG once, then lets go of its object, so the roles it makes stay its own

*Superseded by [D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md) (accepted, 12 November 2026):* a person's session's role is made as its binding's roles are, by CloudNativePG, and no instance that EHOS runs has a managing role.

Amends [D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)
("The managing role on each instance") and [D-55](0055-operator-realises-environments-and-deployments.md)
(what the admission policy lets the operator delete in `ehos-data`).

## Context and problem statement

D-116 has the operator write a CloudNativePG `DatabaseRole` named `ehos_sessions` on each instance:
`LOGIN`, `CREATEROLE`, a member of `pg_signal_backend` (and, with D-149, of
`pg_use_reserved_connections`). OpenBao connects as it to make a person's session's role, renew it
and drop it. From PostgreSQL 16 a role with `CREATEROLE` may alter or drop only the roles it holds
`ADMIN OPTION` on, which PostgreSQL gives it as a membership in each role it creates.

Building it (#1073, step 2 of Stage 14), its review found that CloudNativePG revokes every
membership of a role it manages that the role's `DatabaseRole` does not list, on every reconcile of
that object. Checked on CloudNativePG 1.30.1 and PostgreSQL 18.6, on 28 October 2026, with a role
made for the test and removed afterwards
([#1073's comment](https://github.com/EmpoweredHouse/eh-os/issues/1073#issuecomment-6469849943)):

- a membership granted by hand was gone after the next reconcile, whether `inRoles` listed other
  roles or was absent;
- the annotation `cnpg.io/reconciliationLoop: disabled`, which pauses a `Cluster`, did not pause a
  `DatabaseRole`: it was reconciled, and the membership revoked;
- once the object was deleted, with `databaseRoleReclaimPolicy: retain`, the role stayed with its
  attributes and memberships, and a membership granted afterwards was still there 30 seconds later.

So `ehos_sessions`, as D-116 writes it, loses its hold on every session's role at the next
reconcile, and OpenBao can then neither renew nor drop it. Nothing of this is in a release yet.

## Decision drivers

- `ehos_sessions` keeps `ADMIN OPTION` on every role it makes, for as long as that role lives.
- Nothing at run time uses PostgreSQL's superuser (D-54): CloudNativePG is what makes a role with
  attributes and memberships no other role can give.
- The operator stays within what the admission policy lets it write (D-55), and holds no more than
  it does now: it cannot set the managing role's password to one it chose after the first.

## Considered options

1. **Make it, then let go**: the operator writes the `DatabaseRole`, waits until CloudNativePG has
   applied it, records that on the instance, and deletes the object; the role is kept.
2. **A second role for the sessions**: `ehos_sessions` stays managed and makes, once, an unmanaged
   role that makes the sessions' roles.
3. **The superuser once**: a Job, or the operator through the instance's pod, makes the role as the
   superuser.
4. **Wait for CloudNativePG** to offer a role whose memberships it leaves alone.

## Decision outcome

Chosen option: **"Make it, then let go"**, because it keeps CloudNativePG as the only maker of roles
with attributes, needs no superuser, and leaves a role nothing reconciles afterwards, which is what
a role that makes other roles needs.

- **Making it.** The operator creates the Secret `ehos-sessions-<instance>` in `ehos-data` once,
  with a password it generates, then writes the `DatabaseRole` `<instance>-ehos-sessions` as D-116
  and D-149 describe it, kept when its object goes (`retain`).
- **Letting go.** Once CloudNativePG reports the object applied, for its current generation, any
  pass on the instance marks its `apps` `Database` object with the annotation
  `ehos.empowered.house/sessions-role`, whose value is the uid of the instance's `Cluster`, and then
  deletes the `DatabaseRole` object. A pass that finds the mark deletes the object if it is still
  there (a pass stopped between the two, or another binding's that made it again), and writes
  nothing else. A mark naming another `Cluster`, an earlier one of that name whose role went with
  it, counts for nothing, so the role is made again. The grants Job waits for the mark, not for the
  object.
- **Two bindings at once.** A pass of another binding on the instance may make the object again
  after it was let go; the pass that finds the mark deletes it, whatever made it.
- **The admission policy** lets the operator delete exactly that object, `ehos_sessions` with
  `retain`, so the role stays; and still never lets it delete the Secret, so its password stays the
  one the role was made with. The mark is the operator's to write on its own `Database` object.
- **What nothing keeps any more.** After the object goes, nothing puts the role's attributes back:
  someone with the superuser who changes them is not seen until the instances' inventory
  ([#1071](https://github.com/EmpoweredHouse/eh-os/issues/1071)).
- **D-116's recovery changes.** When OpenBao has lost its connection, D-116 has the operator write a
  new password to the Secret and to OpenBao. Making the object again would have CloudNativePG adopt
  the role and take its memberships, so every open session's role could no longer be ended. How the
  password is replaced is decided with Stage 14's step 3, which writes OpenBao's connection; until
  then the mark stays, and the role keeps its first password.

### Consequences

- Good, because `ehos_sessions` keeps `ADMIN OPTION` on the roles it makes, so OpenBao renews and
  drops them, and nothing EHOS runs revokes it.
- Good, because no superuser is used at run time, and the operator gains only the deletion of one
  object per instance, which leaves the role as it is.
- Bad, because the operator, taken over, can make the object again whenever it likes: CloudNativePG
  then revokes the managing role's hold on every open session's role, so OpenBao can neither renew
  nor drop them, and they stay until someone drops them. No admission rule can refuse it, since a
  rule sees one object, not the mark on another. It gains no access: the password stays the
  Secret's, `VALID UNTIL` still refuses a new sign-in, and the role still ends their connections.
  Mitigation: #1071's inventory finds the roles left.
- Bad, because the Secret `ehos-sessions-<instance>` is what the role's password rests on: once
  someone else deletes it, the operator may create it again with a password it chose, and a
  making of the object would set it. Mitigation: nothing in EHOS deletes it, and the operator may
  not; deleting it by hand is the installation administrator's, who reaches every database anyway.
- Bad, because the role's attributes are no longer held by anything after it is made. Mitigation:
  nothing at run time has the superuser that could change them; #1071 finds a role that differs.
- Bad, because the password cannot be changed by the operator through CloudNativePG while sessions
  are open. Mitigation: step 3 decides how, before OpenBao is given the password.
- Bad, because the mark lives on another object, the instance's `apps` `Database`: deleting that
  object, or its mark, by hand, which nothing does, has the operator make the `DatabaseRole` again,
  and CloudNativePG revoke what the role held until it is let go again a pass later.
- Neutral: an installation that ran the role through its object for a while, before this record,
  does not exist: nothing of D-116's managing role is released.

### Confirmation

- The operator's tests (`test/ehos/operator/deployment_controller_test.exs`): the object is made,
  the mark written once CloudNativePG applied it, the object deleted after the mark, a pass with the
  mark makes nothing again, and the grants wait for the mark.
- The admission test on the cluster (`test/cluster/operator_data_access_test.exs`): the operator may
  delete the managing role's object, with `retain`, and no other kept role's object.
- The cluster test (`test/cluster/binding_test.exs`): once bound, the instance has no managing
  role's object, and the role still makes, ends and drops a session's role.

## Pros and cons of the options

### Make it, then let go

- Good, because CloudNativePG still makes the role, with the memberships no other role can give.
- Good, because the role then belongs to nothing that reconciles it.
- Bad, because nothing restores its attributes, and its password stays the first.

### A second role for the sessions

- Good, because the managed role stays held by CloudNativePG.
- Bad, because `ehos_sessions` cannot give the second role `pg_signal_backend`, which it holds
  without `ADMIN OPTION`, so ending a session's connection would still need `ehos_sessions`.
- Bad, because CloudNativePG revokes `ehos_sessions`'s membership in the second role too, so the
  second role must log in on its own, with a password nothing but `ehos_sessions` set once: two
  roles and two passwords for one job.

### The superuser once

- Good, because the role is made exactly as wanted, by a plain `CREATE ROLE`.
- Bad, because it uses the superuser at run time, which D-54 keeps off: CloudNativePG would have to
  keep its Secret, or the operator could execute in the instance's pod, either of which reaches
  every application's data.

### Wait for CloudNativePG

- Good, because the object would keep holding the role's attributes and password.
- Bad, because no released version offers it, and Stage 14 waits on it.

## More information

Decided under [#1073](https://github.com/EmpoweredHouse/eh-os/issues/1073).

Revisit when CloudNativePG offers a role whose memberships it does not manage: the object could then
stay, and keep the role's attributes and password.
