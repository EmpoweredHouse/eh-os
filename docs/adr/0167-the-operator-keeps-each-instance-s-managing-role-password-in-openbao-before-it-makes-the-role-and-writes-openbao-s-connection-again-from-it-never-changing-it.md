---
status: superseded by D-171
date: 2026-11-04
decision-makers: [Emil]
consulted: [D-55, D-99, D-116, D-150, "#1073", "#1181", OpenBao 2.7.1's database secrets engine and KV version 2]
---

# D-167 · The operator keeps each instance's managing role's password in OpenBao before it makes the role, and writes OpenBao's connection again from it, never changing it

*Superseded by [D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md) (accepted, 12 November 2026):* a person's session's role is made as its binding's roles are, by CloudNativePG, and no instance that EHOS runs has a managing role.

Amends [D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)
("The managing role on each instance": its password, and what happens when OpenBao loses the
connection) and [D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)
(a second mount in OpenBao, written by the operator).

## Context and problem statement

OpenBao connects to each managed instance as `ehos_sessions` to make, renew and drop each person's
session's role (D-116). The operator generates that role's password once and writes it to the Secret
`ehos-sessions-<instance>` in `ehos-data`, from which CloudNativePG made the role
([D-150](0150-the-operator-makes-each-instance-s-managing-role-through-cloudnativepg-once-then-lets-go-of-its-object-so-the-roles-it-makes-stay-its-own.md)).
OpenBao's connection `database/config/<instance>` needs the same password. Two facts stand in the
way of writing it there:

- **The operator cannot read the Secret.** It may create and delete Secrets in `ehos-data`, never read
  one (D-55), since the data CA's key is there. It knows the password only in the pass that
  generated it. A pass stopped after it created the Secret and before it wrote OpenBao leaves a
  password nothing in EHOS can learn again, and the Secret is create-only by admission, so the
  operator cannot replace it.
- **D-116's recovery is gone.** When OpenBao lost the connection, D-116 had the operator generate a
  new password and write it to both places again. D-150 voided that: setting a new password through
  CloudNativePG means making the role's object again, which revokes the role's hold on every open
  session's role. D-150 left the question to Stage 14's step 3
  ([#1073](https://github.com/EmpoweredHouse/eh-os/issues/1073)), before OpenBao is given the
  password.

A third fact: step 2 is released (0.23.0). Every instance with a binding on an installation already
running it has `ehos_sessions`, made with a password that is in its Secret and nowhere else.

## Decision drivers

1. OpenBao and the instance agree on the password after any pass stops at any point, with no
   person's help, for an instance made from this version on.
2. Losing OpenBao's connection, or restoring OpenBao from a snapshot, ends no open session's hold:
   nothing makes the role's object again.
3. The operator gains no permission in the cluster; the governance plane gains nothing.
4. Standard tools do it: OpenBao keeps the value, KV version 2's check-and-set makes the first write
   happen once.

## Considered options

1. **A copy in OpenBao first**: the operator writes the generated password to a KV path of its own
   in OpenBao, once, before it creates the Secret, and reads it from there for every later write of
   the connection.
2. **OpenBao rotates it**: the operator writes the connection, then has OpenBao run `rotate-root`,
   so only OpenBao knows the password afterwards.
3. **A new password by making the object again**: on a lost connection, the operator writes a new
   Secret, under a name with a generation, and makes the role's object again.
4. **The installation's administrator writes it**: the connection is written by hand, from the
   Secret, with the cluster's own access, for every instance.

## Decision outcome

Chosen option: **"A copy in OpenBao first"**, because it is the only one in which a stopped pass
cannot lose the password, and it never changes the password, so nothing makes the role's object
again.

- **The mount.** A KV version 2 mount `ehos-operator`, apart from `ehos`, which the governance plane
  writes (D-99). The operator's policy gains `create` and `read` on
  `ehos-operator/data/instances/*`; no other part gains anything there. The path of an instance's
  copy is `instances/<instance>/sessions`.
- **Making the role.** In the pass that would create the Secret, the operator generates a password
  and writes it to the copy with check-and-set 0, which OpenBao refuses if the copy exists; then it
  reads the copy, and creates the Secret from what it read. A pass stopped anywhere leaves the copy,
  the Secret, or both, holding the same value, since only the first write of the copy succeeds. A
  Secret that exists is kept, as today.
- **The connection.** Once the role is made (D-150's mark), the operator writes the connection from
  the copy, verified against the instance, whenever what it is written from changes; otherwise it
  reads the connection's settings, which hold no password, every ten minutes, and writes it again
  from the copy if it is missing. A pass that failed is tried again after a minute. D-116's settings stand: `verify-full`
  against the data CA, two connections at most, one kept idle, passwords sent as SCRAM verifiers.
- **When OpenBao loses the connection**, the next pass writes it again from the copy. A restore from
  an older snapshot brings back a copy and a connection that hold the same password, since neither
  ever changes.
- **When OpenBao refuses the copy**, on an installation upgraded before its administrator gave
  OpenBao the `ehos-operator` mount and the operator's new policy, the operator makes the role with
  the Secret alone, as before this record, and the copy is missing until the step below.
- **When the copy is missing** (an installation from 0.23.0 to 0.28.0, or an OpenBao rebuilt
  without a snapshot), the operator writes no connection, and the binding's condition says that
  OpenBao holds no password for `ehos_sessions` on that instance. Sessions there are refused; the
  application's own work goes on. The installation's administrator copies the Secret's value into
  the copy's path through `ehos-admin`, as a step of the upgrade written in `docs/INSTALLING.md`,
  beside D-116's policy step; the next pass writes the connection. The administrator's copy
  replaces one kept already: the Secret holds the password the role was made with, so where the two
  differ the Secret's is the right one. They differ when a pass kept a password after an earlier
  pass, refused by OpenBao, had made the Secret; OpenBao then refuses the connection, and the
  binding's condition says to copy again.
- **An installation without OpenBao** (`secrets.enabled: false`) makes the role as today, with the
  Secret alone, and offers no session. Turning OpenBao on later is the case of a missing copy.
- **Ending a binding's sessions.** A deployment's removal ends the sessions on its binding (D-116):
  it removes the binding's two roles from OpenBao and has OpenBao revoke every credential issued on
  them, and it waits while OpenBao does not answer, whether the binding was ever given roles or
  not. It waits for OpenBao to take the revocations, not to finish them: OpenBao ends the
  connections and drops the roles, and tries again by itself when one fails, as when it has lost
  its connection to the instance. An OpenBao that refuses the operator both, as on an installation
  upgraded before its administrator's step, holds no role the operator wrote, and the removal
  goes on, unless the deployment's status says a pass wrote its roles: then a narrowed policy
  keeps them there, and the removal waits.
- **No `rotate-root`, and no other change of the password.** The password stays the one the role was
  made with. Changing it is a decision of its own (below, "Revisit").

### Consequences

- Good, because a stopped pass never loses the password: the copy is written once, before anything
  depends on it, and everything after reads it.
- Good, because no lost connection or restored snapshot makes the role's object again, so open
  sessions' roles stay held, and OpenBao can renew and drop them.
- Good, because the operator gains nothing in the cluster, and the governance plane gains nothing in
  OpenBao.
- Bad, because the operator can now read every instance's managing role's password, which until now
  it held only in the pass that made it. A compromised operator so reaches every schema on every
  instance at once, without deploying anything. It could already reach each application's data by
  running a workload given the application's `DATABASE_URL` (D-55, D-56); this is a shorter way that
  leaves no workload behind. Mitigation: none beyond D-55's; the instances' inventory
  ([#1071](https://github.com/EmpoweredHouse/eh-os/issues/1071)) would find a role it left.
- Bad, because the password is in three places: the Secret, the copy and OpenBao's connection. The
  copy and the connection are in one component, which D-116 already makes one whose compromise
  reaches every application's data.
- Bad, because the password never changes. A password that leaked stays good until the
  installation's administrator changes it with the instance's superuser, the copy and the
  connection with it, while no session is open, or until a later record says how EHOS does it.
- Bad, because an installation running 0.23.0 to 0.28.0 needs its administrator to copy one value
  per instance before sessions work there. Mitigation: it is one step of the upgrade that D-116's
  policies already need, and the binding's condition names the instance.
- Bad, because the first binding on an instance now waits for OpenBao: while OpenBao is unreachable,
  the role is not made, so the grants Job does not run and that binding's deployment waits, as one
  that resolves a secret's value already does (D-99). Bindings on an instance whose role is made do
  not wait. Mitigation: the binding's condition says it waits for OpenBao.
- Neutral: `ehos-admin` gains `create` and `update` on `ehos-operator/data/instances/*` for that step,
  and still reads nothing there. It could already change any policy, so it gains no reach.

### Confirmation

- The operator's tests (`test/ehos/operator/deployment_controller_test.exs`): the copy is written
  before the Secret is created, and a pass that finds it reuses it; a pass stopped between the copy
  and the Secret, or between the Secret and the connection, ends with the three holding one value;
  a missing connection is written again from the copy; a missing copy writes no connection and
  sets the binding's condition; an OpenBao that refuses leaves the Secret alone holding it, and
  lets deployments go; a failed pass is tried again after a minute.
- The chart's tests: the `ehos-operator` mount and the operator's and `ehos-admin`'s policies, and no
  path there in the governance plane's.
- The cluster test (`test/cluster/`): after the connection is deleted from OpenBao, the next pass
  writes it again, and a credential issued afterwards works, while a session's role made before
  the deletion is still dropped when its lease is revoked.

## Pros and cons of the options

### A copy in OpenBao first

- Good, because check-and-set makes the first write the only one, so the order of the writes cannot
  leave two values.
- Good, because recovering the connection needs nothing from a person.
- Bad, because the operator can read the password at any time.

### OpenBao rotates it

- Good, because after the first rotation only OpenBao knows the password: not the Secret, not the
  operator.
- Bad, because a pass stopped between the Secret and the connection still loses the password, so it
  needs the copy as well, or a person.
- Bad, because a restore from a snapshot older than a rotation leaves OpenBao a password the
  instance no longer takes, and only someone with the instance's superuser can set it again.
- Bad, because the Secret then holds a password that no longer works, which misleads whoever
  recovers.

### A new password by making the object again

- Good, because the operator recovers alone, as D-116 meant it to.
- Bad, because CloudNativePG revokes the role's hold on every open session's role (D-150): OpenBao
  can then neither renew nor drop them, and they stay until someone drops them.
- Bad, because the admission policy would have to let the operator create a new Secret per
  generation, which lets a compromised operator set the password whenever it likes.
- Bad, because it still loses the password when a pass stops between the Secret and the connection.

### The installation's administrator writes it

- Good, because the operator never knows the password after the pass that made it.
- Bad, because every new instance, and every application bound to an instance for the first time,
  waits for a person with the cluster's own access.

## More information

Decided under [#1181](https://github.com/EmpoweredHouse/eh-os/issues/1181), Stage 14's step 3. It answers what D-150 left to
that step.

- OpenBao, [KV version 2](https://openbao.org/docs/api/secret/kv/kv-v2/): `cas` 0 writes only if the
  key does not exist.
- OpenBao, [database secrets engine](https://openbao.org/docs/api/secret/databases/): reading a
  connection returns its settings without the password.

Revisit if:

- the password must change on a schedule, or after a leak, while sessions are open;
- CloudNativePG offers a role whose memberships it does not manage (D-150's revisit), since the
  object could then hold the password again;
- the operator should no longer be able to read the password, which leaves options 2 and 4.
