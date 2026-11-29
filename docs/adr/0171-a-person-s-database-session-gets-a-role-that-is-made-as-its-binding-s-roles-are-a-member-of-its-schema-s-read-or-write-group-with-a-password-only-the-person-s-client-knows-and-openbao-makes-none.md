---
status: accepted
date: 2026-11-12
decision-makers: [Emil]
consulted: [D-54, D-55, D-99, D-104, D-115, D-116, D-149, D-150, D-167, D-170, "#1541", "#1542", "the audit of Stage 14's steps 2 and 3 (#1527 to #1541)", CloudNativePG 1.30.1's DatabaseRole, PostgreSQL 18's signalling and role membership]
---

# D-171 · A person's database session gets a role that is made as its binding's roles are, a member of its schema's read or write group, with a password only the person's client knows, and OpenBao makes none

*Amended by [D-191](0191-a-data-session-calls-no-routine-of-its-schema-so-a-statement-that-makes-postgresql-call-one-for-it-is-refused.md) (accepted, 20 November 2026):* the write group gets no `EXECUTE` on a routine of the schema; what a write session may execute (#1075) is decided as no grant.

*Amended by [D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md) (accepted, 16 November 2026, not built yet):* the two group roles are made on a resource outside the installation too, and no session's role is: the rule for a session on a database outside is not used.

*Amended by [D-177](0177-a-session-opened-alone-signs-in-within-2-seconds-and-50-opened-together-within-30-seconds-while-cloudnativepg-makes-their-roles.md) (accepted, 14 November 2026):* a session opened alone signs in within 2 seconds, and each of 50 opened together within 30 seconds, in place of 2 seconds for 50 at once.

*Amended by [D-178](0178-the-keeper-reaches-every-pod-of-an-instance-through-a-headless-service-the-chart-writes-beside-each-cluster.md) (accepted, 14 November 2026):* the keeper reaches every pod of an instance through a headless Service the chart writes beside each `Cluster`.

*Amended by [D-194](0194-a-data-session-s-role-signs-in-only-from-a-relay-in-ehos-data-that-carries-the-data-gateway-s-connections-and-holds-nothing.md) (accepted, 23 November 2026):* `pg_hba` admits a session's role, by its name's pattern, from the data relay's pods alone, as it admits `ehos_keeper` from the keeper's.

*Amended on 26 November 2026 ([#1594](https://github.com/EmpoweredHouse/eh-os/issues/1594),
[#1595](https://github.com/EmpoweredHouse/eh-os/issues/1595)):* the operator keeps, in the session's
status, the version the API server gave the Secret it created, before it writes the role's
`DatabaseRole`, and ends the session when CloudNativePG first applies another; before, a Secret
replaced before that first application was not noticed. And a live session's role takes its
session's end moved earlier: the admission policy admits a `validUntil` no later than the one the
role has, with its sign-in, group and inheritance unchanged, and the operator writes it.
CloudNativePG 1.30.1 applies a changed object with `ALTER ROLE … VALID UNTIL`, and the keeper
follows `rolvaliduntil`.

Supersedes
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
`ehos-data`),
[D-54](0054-resources-bindings-and-a-schema-with-two-roles.md) (two more roles for a binding, and
what the grants Job grants),
[D-26](0026-one-image-two-roles.md) (one more role of the image, the keeper),
[D-28](0028-cluster-api.md) (one more kind, `EhosSession`) and
[D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)
(what ends a session's connections on the instance, which role holds a reserved connection for
it, and that the governance plane hands no password on). In D-116's "A session", opening one asks
OpenBao nothing, no response carries a password, and an end revokes no lease; in its "The
network", OpenBao gets no way to `ehos-data`. What D-116 says of who may open a session, of what
is checked and recorded, of who may end one, and of `ehosctl`'s commands, stands; so does D-149's
gateway.

## Context and problem statement

D-116 gives each person's database session a PostgreSQL role of its own and has OpenBao's database
secrets engine make and drop it. Steps 2 and 3 of
[Stage 14](../plans/stage-14-reaching-an-applications-data-through-ehos.md) built what that
needs. Step 2 is released (from 0.24.0). Step 3 is on `main` and in no release: the latest is 0.28.0.
Steps 4 to 9 are not built.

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
- The governance plane holds the right to issue a credential on any schema, on `main` with no
  code that uses it, and would pass each password in a response.
- A removal waits only until OpenBao takes a revocation, which OpenBao gives up on after six
  attempts, and a restored OpenBao answers success for a lease it no longer knows.
- An installation would need a step by hand in OpenBao at each change of a policy, since OpenBao
  sets itself up once (D-99).

D-116 chose the engine over "the operator, as a CloudNativePG `DatabaseRole` with `validUntil`"
for three reasons: `validUntil` leaves open connections running; the password would need a new
reader of Secrets; each session would be a cluster object. Two of the three have answers now, and
[#1542](https://github.com/EmpoweredHouse/eh-os/pull/1542) measured them on the cluster
([its results](https://github.com/EmpoweredHouse/eh-os/issues/1541#issuecomment-6833535558)).

A second thing makes the decision necessary now.
[D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)
(proposed) adds a database outside the installation, where a Job makes a binding's roles as a
managing role the administrator gave. With D-116 as it is, EHOS would have three makers of roles
(CloudNativePG, that Job, OpenBao) and, on a database outside, two standing roles that make
roles.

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
  verifier. With it alone nobody signs in; TLS from the client to the instance, which D-149
  keeps end to end, keeps the sign-in's exchange from whoever holds it. The governance plane and
  the object's schema refuse a value that is not exactly a verifier (`SCRAM-SHA-256$`, an
  iteration count from 4096 to a ceiling, a salt of bounded length and two 32-byte keys, each in
  standard padded base64, with nothing before or after): CloudNativePG forwards a password in
  that form unchanged (#1542), and would hash as a password in clear a value it does not read as
  one. An `EhosSession`'s verifier never changes after it is written.
- **The role, on a managed instance.** The operator writes a Secret with the verifier and a
  `DatabaseRole`: `login`, `validUntil` the session's end, a connection limit of 3, `inRoles` one
  group of the binding's schema, dropped with its object. The admission policy admits it only so:
  a session's name, in the object and the Secret named for it, exactly one group, of the schema
  its label names, no other attribute, and a lifetime of at most the installation's ceiling from
  its creation. It admits a group role only without login, password, certificate or membership,
  kept when its object goes. The only changes it admits to a session's role are those of its end.
- **Its end.** At a session's end, or when it is ended early, the operator changes the role's
  object: no login, no group, `validUntil` that moment. CloudNativePG applies it, and from then
  the role takes no sign-in and a new statement of it has no privilege through its group. What a
  connection already holds it keeps until the keeper ends it: a group it took on with `SET ROLE`,
  which CloudNativePG's membership allows, an open cursor, an open transaction and its locks. The
  operator then deletes the object, and after it the Secret, and CloudNativePG drops the role. A
  removal of a deployment ends its binding's sessions this way first. The operator watches a
  session's `DatabaseRole` for this; it watches none in `ehos-data` today.
- **The keeper.** One part of EHOS's image in `ehos-data` (`EHOS_ROLE=keeper`), which the chart
  writes, with no listener and no service account's token. On every pod of each managed instance
  it signs in as `ehos_keeper`: a member of `pg_signal_backend` and
  `pg_use_reserved_connections`, within the three connections `ehos_sessions` had, so an
  instance's sizing stands (D-149), with no password, and a certificate that CloudNativePG
  issues; `pg_hba` admits it with that certificate from the keeper's pods and
  refuses it from anywhere else. Every few seconds it ends each backend of an `ehos_s_` role past
  its `rolvaliduntil` or without login, and each backend whose role is gone. This is what ends a
  session at its time with the governance plane, the operator and OpenBao stopped. An early end
  needs the operator and CloudNativePG too; until they have acted, the gateway has closed the
  session's tunnels (D-149), within fifteen seconds.
- **A role that owns something.** A session can make a large object or set default privileges,
  and CloudNativePG never drops what a role owns: such a role's object stays `Terminating`. By
  then the role is without login and without its group. The operator, which writes
  `ehos_keeper`'s object on each instance and nothing else writes it, adds that role to its
  `inRoles`; the keeper runs `DROP OWNED BY` as a member of a role that holds nothing; the
  operator takes it out again before the role is dropped and before it adds another, since one
  name that is gone fails the whole change. The admission policy admits `ehos_keeper` only in the
  object named for its instance, with its login, its certificate, its connection limit, no
  password, both predefined roles, and beside them a bounded number of names of sessions' roles.
  No other object may name it or ask for a certificate, and it is never deleted. What a session
  made as its group belongs to the group and stays (below).
- **OpenBao.** The `database` and `ehos-operator` mounts, the additions to the three policies,
  OpenBao's way to `ehos-data` and the data CA in its pod are taken out before 0.29.0 is released,
  so no installation takes a step in OpenBao for sessions. OpenBao keeps secrets' values (D-99).
- **What step 2 made goes.** When the operator starts, for every managed instance, it makes
  `ehos_sessions`'s object once more: without login, without `createrole`, without a membership,
  its password removed (`disablePassword`), dropped with its object. CloudNativePG's apply alone
  disarms the role: it cannot sign in, make a role or end a connection. Each binding's grants Job
  revokes what it granted to `ehos_sessions` and the default privileges for it, and the operator
  deletes the object once every binding on the instance has run it. A schema kept from a removed
  deployment has no Job, and EHOS holds no superuser: there the drop is refused, the disarmed
  role stays, the operator reports the instance, and the guide gives the installation
  administrator the statement. The admission policy admits `ehos_sessions` in no other shape any
  more. The Secret `ehos-sessions-<instance>` is the installation administrator's to delete
  afterwards. From step 2 these stay: `EXECUTE`
  taken from `PUBLIC` on a schema's routines, the reserved connections, `authentication_timeout`,
  `log_connections`, and the data CA's rotation (D-149).
- **A database outside the installation** is D-170's, and its plan's, to build. This record gives
  it the rule:
  the part that makes a binding's roles there makes the two groups with them and a session's role
  the same way, as the managing role the administrator gave, so no `ehos_sessions` is made there,
  OpenBao gets no way out of the cluster. What ends a session's connections there is not part of
  the rule. The managing role can: it holds `ADMIN` on each role it made, and grants itself the
  membership that ending its connections needs, with no `pg_signal_backend`. Or a role that
  reads nothing can, as the keeper is on a managed instance, which needs `pg_signal_backend`
  there. D-170's step for sessions chooses.
- **The threat model.** The
  [threat model](../architecture/cross-cutting/threat-model.md)'s rows for OpenBao, the operator
  and `ehos-data` change with the steps that build it.

### Consequences

- Good, because no role on a managed instance reaches more than one schema, and nothing EHOS
  keeps signs in as one that could.
- Good, because no part of EHOS holds a session's password when `ehosctl` made it, and none
  passes through the governance plane, which no longer sees a session's password at all. D-116's
  "an interface returns it" no longer holds.
- Good, because nobody writes SQL for a privileged role to run: the roles are objects, and the
  keeper's statements are code.
- Good, because a session that ended loses its group when CloudNativePG applies its end, so a
  new statement over a connection still open is refused, before the keeper has ended it. With
  D-116 an open connection kept its privileges until OpenBao reached the instance. It does not
  hold for a connection that took its group on, a cursor or a transaction already open.
- Good, because a compromised OpenBao reaches secrets' values, as before Stage 14, and a restore
  of OpenBao loses no session.
- Good, because no upgrade needs a step in OpenBao by hand for sessions.
- Good, because a session sees a table made after it opened, which D-116 lists as a cost.
- Good, because twelve open issues of Stage 14 have nothing left to fix (#1528 to #1534, #1537,
  #1185, #1501, #1502, #1511). Five change shape: #1527 (the keeper holds what `ehos_sessions`
  did not need), #1535 (a session written during a removal), #1536 (an instance made again gets
  no grants, for the groups too), #1186 (the operator's logins to OpenBao for secrets) and #1187
  (a removal that waits for a session's object).
- Bad, because step 2 is released and is taken back, and step 3 is removed from `main`.
- Bad, because opening a session needs the operator and CloudNativePG's operator running, and
  costs two objects in `ehos-data` and a reconcile of the instance's `Cluster` at its opening and
  at its end. In #1542 a session waited 322 to 414 ms for 9 of 12, and about 30.3 s for the other
  3, which equals CloudNativePG's `databaseRoleReconciliationInterval`, at which it requeues a
  role. The likely cause, read in its source and not shown: the instance may read only the
  Secrets its own `Role` names, CloudNativePG's operator adds a new role's Secret there after the
  object exists, and an instance that reconciles first fails and waits. The step that builds it
  shows the cause. The operator touches an object whose status says the Secret could not be
  read, a bounded number of times, and holds no pass to wait.
- Bad, because the keeper is one more part to run, and its role can end any connection on the
  instance but a superuser's: the applications' and replication's too. Mitigation: no password, a
  certificate, `pg_hba` from the keeper's pods alone, a connection limit, and an object the
  admission policy holds.
- Bad, because while the keeper drops what an ended session's role owns, it is a member of that
  role. The role holds nothing then, unless a compromised operator adds a role that has not
  ended: whoever also holds the keeper's certificate then holds that session's group. A rule sees
  one object, so it cannot refuse that.
- Bad, because a compromised operator can make a session's role on any schema of an instance with
  a verifier of its own, make it again at its end without limit, and replace a live session's
  Secret, so it signs in as that session and the instance's log names its person. It reads each
  application's `DATABASE_URL` in the environments today (D-55), so it gains no data; it gains a
  sign-in that is not the application's. It no longer gains what D-167 gave it. A later check may
  compare an instance's `ehos_s_` roles with the open sessions
  ([#1071](https://github.com/EmpoweredHouse/eh-os/issues/1071)).
- Bad, because a compromised governance plane can write an `EhosSession` for any schema, as it
  could ask OpenBao for a credential (D-115). Its way to an instance is unchanged: none of its
  own (D-125), and the gateway for a client outside. The object is in the cluster, where the
  operator and whoever reads the cluster see it; a credential OpenBao issued was in OpenBao's
  audit alone.
- Bad, because with the keeper stopped, a connection stays open after its session's planned end;
  `VALID UNTIL` refuses a new sign-in, and the gateway closes its tunnels (D-149). A connection
  made from an environment's pod passes no gateway.
- Bad, because a session can still fill an instance's storage with large objects until it ends
  (D-116), and hold a lock on a table until the keeper ends it. A large object, or a default
  privilege, that it made after `SET ROLE` to its group belongs to the group: it stays after the
  session, the next session of that level can use it, and nothing removes it. Taking the
  functions that make a large object from `PUBLIC` would take them from applications, whose
  roles hold them through `PUBLIC` alone.
- Bad, because a session's timeouts and `search_path` are no longer set on its role:
  CloudNativePG's object has no field for them. `ehosctl` sets them for the connection. A role
  could always set its own back, so they were never a bound.
- Bad, because the verifier of a session's password is in an object the governance plane's
  database and the cluster hold, and a client that is not `ehosctl` may have made it from a weak
  password, which whoever reads them can then guess. It is for a role that lives hours.
- Neutral: sessions take the same connections from an instance (D-149). The keeper's are counted
  in the connections an instance reserves, as `ehos_sessions`'s were.

### Confirmation

To be written with the plan's steps. #1542's test is not merged; its cases move into them.

- P-3, on the cluster: a session's role reads its schema and cannot insert at the read level,
  cannot use another application's schema, cannot create a table or a temporary table, and
  cannot call a function the migrations made.
- On the cluster: a credential stops working at its end, with the governance plane, the operator
  and OpenBao scaled to nothing: the keeper ends the open connection and a new sign-in is
  refused. D-116 promised this and nothing tested it
  ([#1538](https://github.com/EmpoweredHouse/eh-os/issues/1538)).
- On the cluster: with the keeper stopped, a new statement of a session ended early is refused
  over the connection it holds, and of a connection whose role was dropped. A connection that
  took its group on, an open cursor and an open transaction keep what they had then, and each is
  ended within the keeper's interval once it runs.
- On the cluster: `ehos_keeper` cannot read a schema, cannot sign in from a pod that is not the
  keeper's, and signs in and ends an expired session while sessions hold every connection the
  instance does not reserve.
- On the cluster: a session whose role made a large object, and one that set default privileges,
  are each dropped, and the keeper could read no schema meanwhile.
- On the cluster, as the operator's account: a `DatabaseRole` for a session with two groups,
  another schema's group, `pg_signal_backend`, `createrole`, no `validUntil`, a lifetime past the
  ceiling, or kept when its object goes, is each refused; so is a group role with a login or a
  membership, a change to a session's role that is not its end, `ehos_keeper` with a group or an
  application's role, without one of its two predefined roles or its certificate, in a second
  object, its deletion, and `ehos_sessions` in the shape step 2 gave it.
- On the cluster: after an upgrade from 0.28.0, once the operator has started, `ehos_sessions`
  cannot sign in, make a role or end a connection on any instance, and no role but the
  instance's own holds `CREATEROLE`. An instance whose bindings all ran their grants has no
  `ehos_sessions`; one with a kept schema of a removed deployment keeps it disarmed, and says
  so.
- No password in EHOS's database, logs, audit record, objects or Secrets: only verifiers. A
  request that sends anything else as one is refused, a value with a line's end after it or in
  unpadded base64 among them, and the role holds exactly what was sent.
- The time from the request that opens a session to its first sign-in, for 50 sessions opened at
  once through EHOS's API, recorded on the step's issue, with no session past 2 seconds.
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

- Good, because step 2 stays and step 3 is released as it is, and a session opens in one request
  to OpenBao.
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

- Good, because it needs nothing else of EHOS running to end a session at its time, and holds no
  privilege on a schema.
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

Not checked, and the plan's steps settle it:

- why one apply in four waited 30 seconds, and that touching the object ends the wait;
- an update of a session's role through the admission policy, bound to the operator's account:
  #1542 sent creates alone, as dry runs, under a policy bound by a label;
- that CloudNativePG applies a role's end (no login, no group) as this record needs, and what a
  backend keeps then: read in PostgreSQL's rules, not run;
- how the keeper reaches every pod of an instance with more than one, with no access to the
  cluster's API: CloudNativePG's services balance across pods;
- the keeper dropping what an ended role owns: #1542 used a role of its own for it, on a large
  object alone, and a session can also set default privileges as its group, which CloudNativePG
  lets it take on;
- `pg_hba` by `podSelectorRefs`, and the keeper's certificate from `clientCertificate` on a
  `DatabaseRole`, which were read and not run;
- that revoking leaves `ehos_sessions` with nothing that refuses its drop, a session's role left
  from a test among them;
- sessions opened at once: #1542 opened them one at a time, and signed in from inside the pod.
- how a live session's Secret that was replaced is noticed: CloudNativePG reads a Secret again
  at once only when it carries its reload label.

Revisit if:

- the wait for a session's role cannot be brought under 2 seconds;
- CloudNativePG offers a role's settings (`ALTER ROLE … SET`) on its object;
- recording what a session ran is built (the roadmap's "not yet"), which a proxy that reads the
  protocol would do and which changes who holds what.
