---
status: proposed
date: 2026-11-12
decision-makers: []
consulted: [D-54, D-55, D-99, D-104, D-115, D-116, D-149, D-150, D-167, D-170, "#1541", "#1542", "the audit of Stage 14's steps 2 and 3 (#1527 to #1541)", CloudNativePG 1.30.1's DatabaseRole, PostgreSQL 18's signalling and role membership]
---

# D-171 · A person's database session gets a role that is made as its binding's roles are, a member of its schema's read or write group, with a password only the person's client knows, and OpenBao makes none

Once accepted, it supersedes
[D-150](0150-the-operator-makes-each-instance-s-managing-role-through-cloudnativepg-once-then-lets-go-of-its-object-so-the-roles-it-makes-stay-its-own.md)
and
[D-167](0167-the-operator-keeps-each-instance-s-managing-role-password-in-openbao-before-it-makes-the-role-and-writes-openbao-s-connection-again-from-it-never-changing-it.md),
whose managing role no longer exists, and amends
[D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)
("Decision outcome": who makes a session's role and how it gets its privileges; "The managing role
on each instance"; "A session's role"; "What OpenBao lets each part do"),
[D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)
(OpenBao holds secrets' values again, and nothing else),
[D-55](0055-operator-realises-environments-and-deployments.md) (what the operator writes in
`ehos-data`) and
[D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)
(what ends a session's connections). What D-116 says of who may open a session, of a session's
record and its end, and of `ehosctl`, stands; so does all of D-149's gateway.

## Context and problem statement

D-116 gives each person's database session a PostgreSQL role of its own and has OpenBao's database
secrets engine make and drop it. Steps 2 and 3 of
[Stage 14](../plans/stage-14-reaching-an-applications-data-through-ehos.md) built what that needs
and are released (0.23.0, 0.29.0); steps 4 to 9 are not built.

An audit of those two steps on 12 November 2026
([#1541](https://github.com/EmpoweredHouse/eh-os/issues/1541) and the issues it names) found that
the design rests on one thing with four holders. OpenBao connects to each instance as a role,
`ehos_sessions`, that holds every application schema's rows with grant option, makes roles and
can end any connection. Before Stage 14 no credential reached more than one application's schema.
What followed from it:

- CloudNativePG revokes the memberships such a role gets, so its object is made and then deleted
  (D-150), and nothing keeps the role afterwards.
- Its password then cannot change. It is kept in a Secret, in OpenBao's KV and in OpenBao's
  connection, and the operator reads it (D-167). `pg_hba` takes it from any application's pod on
  the instance.
- The operator writes the SQL OpenBao runs as that role. OpenBao's audit hashes it.
- The governance plane holds the right to issue a credential on any schema, live since 0.29.0
  with no code that uses it, and passes each password in a response.
- A removal waits only until OpenBao takes a revocation, which OpenBao gives up on after six
  attempts, and a restored OpenBao answers success for a lease it no longer knows.
- An installation needs a step by hand in OpenBao at each change of a policy, since OpenBao sets
  itself up once (D-99).

D-116 chose the engine over "the operator, as a CloudNativePG `DatabaseRole` with `validUntil`"
for three reasons: `validUntil` leaves open connections running; the password would need a new
reader of Secrets; each session would be a cluster object. Two of the three have answers now, and
[#1542](https://github.com/EmpoweredHouse/eh-os/pull/1542) measured them on the cluster
([its results](https://github.com/EmpoweredHouse/eh-os/issues/1541#issuecomment-6833535558)).

A second thing makes the decision necessary now.
[D-170](https://github.com/EmpoweredHouse/eh-os/pull/1546) (proposed) adds a database outside the
installation, where a Job makes a binding's roles as a managing role the administrator gave. With
D-116 as it is, EHOS would have three makers of roles (CloudNativePG, that Job, OpenBao) and, on a
database outside, two standing roles that make roles.

## Decision drivers

1. No credential that EHOS keeps reaches more than one application's data, on an instance EHOS
   runs.
2. A person never acts as the application, and the instance's log names the session (D-116,
   driver 1).
3. A session ends on time, its open connections too, with the governance plane, the operator and
   OpenBao stopped (D-116, driver 3).
4. No part of EHOS holds a session's password.
5. One seam says who makes a role on a database: what makes a binding's roles for a provider makes
   its sessions' roles.
6. A governance plane, an operator or an OpenBao that someone has taken over gains no reach it did
   not have before Stage 14.
7. Standard tools do what they already do (D-116, driver 6): CloudNativePG keeps roles, PostgreSQL
   refuses a password after `VALID UNTIL`.
8. A person waits no longer for a session than for a page.

## Considered options

Who makes a session's role:

1. **What makes the binding's roles**: on a managed instance CloudNativePG, from a `DatabaseRole`
   the operator writes.
2. **OpenBao's database engine, hardened**: `ehos_sessions` signs in with a certificate and has no
   password, without `pg_signal_backend`, the lease paths narrowed, the governance plane's rights
   given with step 4.
3. **OpenBao's database engine as built** (D-116, D-150, D-167).
4. **A managing role on every instance, used by a part of EHOS's own** in `ehos-data`, the same
   on a managed instance and outside.

How a session's role gets its privileges:

1. **Membership in a read or a write group role of its schema.**
2. **Granted directly when the role is made** (D-116).

Who holds a session's password:

1. **The person's client alone**, which sends a SCRAM-SHA-256 verifier.
2. **Whatever makes the role generates it**, and it passes through the governance plane (D-116).

What ends a session's open connections:

1. **A keeper in `ehos-data`** whose role may end connections and read nothing.
2. **OpenBao's lease** (D-116).
3. **The data gateway closing its tunnels**, alone.

## Decision outcome

Chosen: **what makes the binding's roles**, **group roles**, **the person's client alone** and
**a keeper**, because together they leave no role on a managed instance that reaches more than one
schema, no password with any part of EHOS, and no SQL that a part of EHOS writes for another to
run; and because they remove D-150 and D-167 instead of working around what those work around.

- **Two group roles per schema.** For each binding the operator writes two more `DatabaseRole`s,
  `<schema>_read` and `<schema>_write`, without login, kept as the binding's roles are. The grants
  Job, still the schema's owner, grants `USAGE` on the schema and `SELECT` on its tables and
  sequences to both, and `INSERT`, `UPDATE`, `DELETE` and the sequences' `USAGE` to the write
  group, on what exists and by default. It grants nothing `WITH GRANT OPTION`. What a write
  session may execute ([#1075](https://github.com/EmpoweredHouse/eh-os/issues/1075)) becomes a
  grant to the write group.
- **A session is an object.** Having decided and recorded a session (D-116, "A session"), the
  governance plane writes an `EhosSession` in `ehos-system`: the application × environment, the
  level, the role's name (`ehos_s_` and 20 random characters), the verifier, the session's public
  key (D-149) and its end. It writes nothing but EHOS's objects today (D-90), and this is one
  more. It asks OpenBao nothing.
- **The password.** `ehosctl` makes it and sends its SCRAM-SHA-256 verifier with the request that
  opens the session. The governance plane, the object, the operator and the Secret hold the
  verifier, with which nobody signs in. CloudNativePG forwards a password in that form unchanged,
  and the role then held exactly the verifier sent (#1542).
- **The role, on a managed instance.** The operator writes a Secret with the verifier and a
  `DatabaseRole`: `login`, `validUntil` the session's end, a connection limit of 3, `inRoles` one
  group of the binding's schema, dropped with its object. The admission policy admits it only so:
  a session's name, exactly one group, of the schema its label names, no other attribute, and a
  lifetime of at most the installation's ceiling from its creation.
- **Its end.** At a session's end, or when it is ended early, the operator sets `validUntil` to
  that moment, waits for the keeper's interval, and deletes the object and the Secret;
  CloudNativePG drops the role. A removal of a deployment deletes its binding's sessions first.
- **The keeper.** One part of EHOS's image in `ehos-data` (`EHOS_ROLE=keeper`), written by the
  chart, with no listener and no access to the cluster's API. On each managed instance it signs in
  as `ehos_keeper`: a role the chart writes, a member of `pg_signal_backend` and nothing else,
  with no password, admitted by `pg_hba` with a certificate, from the keeper's pods alone. Every
  few seconds it ends each backend of an `ehos_s_` role past its `rolvaliduntil`, and each backend
  whose role is gone. It reads no schema.
- **A role that owns something.** A session can make a large object or set its own default
  privileges, and CloudNativePG never drops what a role owns: such a role's object stays
  `Terminating`. Two things answer it. The chart takes `EXECUTE` on the functions that make a
  large object from `PUBLIC` when an instance is made, and the upgrade's guide gives the statement
  for an instance that exists. And when an object stays `Terminating` for that reason, the
  operator adds its role to `ehos_keeper`'s `inRoles`; the keeper runs `DROP OWNED BY`; the
  operator takes it out again. The role is expired and its backends are ended by then.
- **OpenBao.** The `database` and `ehos-operator` mounts, the additions to the three policies,
  OpenBao's way to `ehos-data` and the data CA in its pod go. OpenBao keeps secrets' values (D-99).
- **What steps 2 and 3 made goes.** The grants Job revokes what it granted to `ehos_sessions` and
  the default privileges for it; the operator then makes the role's object once more, dropped
  with its object, and deletes it, so CloudNativePG drops the role with no superuser. The Secret
  `ehos-sessions-<instance>` is the installation administrator's to delete, with the two mounts;
  the guide's step for 0.29.0 becomes one that removes them. From step 2 these stay: `EXECUTE`
  taken from `PUBLIC` on a schema's routines, the reserved connections, `authentication_timeout`,
  `log_connections`, and the data CA's rotation (D-149).
- **A database outside the installation** is D-170's to decide. This record gives it the rule:
  the part that makes a binding's roles there makes the two groups with them and a session's role
  the same way, as the managing role the administrator gave, so no `ehos_sessions` is made there,
  OpenBao gets no way out of the cluster, and that managing role needs no `pg_signal_backend`: it
  administers the roles it made.

### Consequences

- Good, because no role on a managed instance reaches more than one schema, and nothing EHOS
  keeps signs in as one that could.
- Good, because no part of EHOS holds a session's password, and none passes through the
  governance plane. D-116's "an interface returns it" no longer holds.
- Good, because nobody writes SQL for a privileged role to run: the roles are objects, and the
  keeper's two statements are code.
- Good, because a compromised OpenBao reaches secrets' values, as before Stage 14, and a restore
  of OpenBao loses no session.
- Good, because an upgrade needs no step in OpenBao by hand for sessions, now or later.
- Good, because a session sees a table made after it opened, which D-116 lists as a cost.
- Good, because sixteen open issues of Stage 14 have nothing left to fix (#1527 to #1535, #1537,
  #1185, #1186, #1187, #1501, #1502, #1511).
- Bad, because two released steps are taken back, and an installation that took 0.29.0's step in
  OpenBao takes another to remove it.
- Bad, because the operator is on the path of opening a session, and a session is two objects in
  `ehos-data`. A session waits for one apply by CloudNativePG: 322 to 414 ms for 9 of 12 in
  #1542, and about 30.3 s for the other 3, which is CloudNativePG's interval after a reconcile
  that failed (`databaseRoleReconciliationInterval`). The cause was not found. The step that
  builds it finds it, and until it is found the operator writes the Secret, then the object, and
  touches an object that is not applied within a second, which starts a reconcile.
- Bad, because the keeper is one more part to run, and its role can end any connection on the
  instance but a superuser's, the applications' too. It reads no data. Mitigation: no password, a
  certificate, `pg_hba` from the keeper's pods alone, written by the chart and not by the
  operator.
- Bad, because a compromised operator can make a session's role on any schema of an instance,
  with a verifier of its own: the admission rule takes the schema from a label the operator sets.
  It reads each application's `DATABASE_URL` in the environments today (D-55), which gives it the
  runtime and the owner role, so it gains no data. It no longer gains what D-167 gave it.
- Bad, because a compromised governance plane can write an `EhosSession` for any schema, as it
  could ask OpenBao for a credential (D-115). The object is in the cluster, where the operator
  and whoever reads the cluster see it; a credential OpenBao issued was in OpenBao's audit alone.
- Bad, because with the keeper stopped, an open connection outlives its session until the keeper
  runs again; `VALID UNTIL` still refuses a new sign-in. With D-116 the same held with OpenBao
  sealed.
- Bad, because a session's timeouts and `search_path` are no longer set on its role:
  CloudNativePG's object has no field for them. `ehosctl` sets them for the connection. A role
  could always set its own back, so they were never a bound.
- Bad, because the verifier of a session's password is in an object the governance plane's
  database and the cluster hold. It is of a password of 32 random bytes, for a role that lives
  hours.
- Neutral: sessions take the same connections from an instance (D-149). The keeper holds one per
  instance, where OpenBao held up to two.

### Confirmation

To be written with the plan's steps. #1542's test is not merged; its cases move into them.

- P-3, on the cluster: a session's role reads its schema and cannot insert at the read level,
  cannot use another application's schema, cannot create a table or a temporary table, and
  cannot call a function the migrations made.
- On the cluster: a credential stops working at its end, with the governance plane, the operator
  and OpenBao scaled to nothing: the keeper ends the open connection and a new sign-in is
  refused. D-116 promised this and nothing tested it
  ([#1538](https://github.com/EmpoweredHouse/eh-os/issues/1538)).
- On the cluster: `ehos_keeper` cannot read a schema, and cannot sign in from a pod that is not
  the keeper's.
- On the cluster: a session whose role set its own default privileges is dropped, and a session
  cannot make a large object.
- On the cluster, as the operator's account: a `DatabaseRole` for a session with two groups,
  another schema's group, `pg_signal_backend`, `createrole`, no `validUntil`, a lifetime past the
  ceiling, or kept when its object goes, is each refused.
- On the cluster: after an upgrade from 0.29.0, no instance has `ehos_sessions`, and no role
  there holds a privilege on more than one schema but the instance's own.
- No password in EHOS's database, logs, audit record, objects or Secrets: only verifiers.
- The time from the request that opens a session to its first sign-in, over 50 sessions, recorded
  on the step's issue, with no session past 2 seconds.
- The chart's tests: no `database` mount, no policy that names it, no rule from OpenBao to
  `ehos-data`.

## Pros and cons of the options

### What makes the binding's roles

- Good, because CloudNativePG's management of memberships, which D-150 works around, is the
  mechanism.
- Good, because it is the seam D-54 has and D-170 widens.
- Bad, because a session costs two objects and one apply, and the operator must be running to
  open one.

### OpenBao's database engine, hardened

- Good, because the released steps stay, and a session opens in one request to OpenBao.
- Good, because the password and its three copies go.
- Bad, because the role that reaches every schema stays, with the SQL the operator writes, the
  governance plane's right to issue, and OpenBao as a part whose compromise reaches every
  application's data.
- Bad, because the certificate needs a client CA the chart provides, which was not tried, and
  D-150 stays.

### OpenBao's database engine as built

- Good, because nothing changes.
- Bad, because of everything the audit found.

### A managing role on every instance, used by a part of EHOS's own

- Good, because one mechanism serves a managed instance and a database outside.
- Bad, because it puts back, on a managed instance, a role that reaches every schema, and D-150's
  problem with it: CloudNativePG makes it and revokes what it then holds.

### Membership in a group role

- Good, because a session's role holds no privilege of its own, and sees new tables.
- Bad, because two more roles per binding.

### Granted directly

- Good, because no group roles.
- Bad, because something must hold every schema's privileges with grant option.

### The person's client alone

- Good, because a stolen response, object or Secret signs in nowhere.
- Bad, because `ehosctl` computes a verifier, and a client that is not `ehosctl` must too.

### A keeper

- Good, because it needs nothing else of EHOS running, and reads no data.
- Bad, because it is a part to run, with the right to end connections.

### The data gateway closing its tunnels, alone

- Good, because no role on the instance at all.
- Bad, because a connection that does not pass the gateway, from an environment's pod, outlives
  its session; `pg_hba` cannot hold a session's role to the gateway, whose pods are in another
  namespace.

## More information

Decided under [#1541](https://github.com/EmpoweredHouse/eh-os/issues/1541).

- The measurement: [#1542](https://github.com/EmpoweredHouse/eh-os/pull/1542), closed unmerged,
  and [its results](https://github.com/EmpoweredHouse/eh-os/issues/1541#issuecomment-6833535558),
  from CI's Cluster job on `ebdd52ac`.
- PostgreSQL 18, `pg_signal_backend()` in `src/backend/storage/ipc/signalfuncs.c`: a role may
  signal a backend whose role it has the privileges of, or with `pg_signal_backend`; never a
  superuser's.
- CloudNativePG 1.30,
  [declarative role management](https://cloudnative-pg.io/docs/1.30/declarative_role_management):
  a password in SCRAM-SHA-256 form is forwarded unchanged; a role that owns objects stays
  `Terminating`. [PostgreSQL configuration](https://cloudnative-pg.io/docs/1.30/postgresql_conf):
  `podSelectorRefs` gives `pg_hba` the addresses of pods in the `Cluster`'s namespace.

Not checked, and the plan's steps settle it: `pg_hba` by `podSelectorRefs`, and the keeper's
certificate from `clientCertificate` on a `DatabaseRole`, were read and not run; that the grants
Job's revocation leaves `ehos_sessions` with nothing that refuses its drop; why one apply in four
waited 30 seconds.

Revisit if:

- the wait for a session's role cannot be brought under 2 seconds;
- CloudNativePG offers a role's settings (`ALTER ROLE … SET`) on its object;
- recording what a session ran is built (the roadmap's "not yet"), which a proxy that reads the
  protocol would do and which changes who holds what.
