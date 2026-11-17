# Stage 14 · Reaching an application's data through EHOS

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything the
stage opens goes under the [Stage 14 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/11); a step's issue is opened when the step starts, in
eh-os, also when its code is in ehos-tools (then ehos-tools has an issue of its own).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · This plan, the stage in ROADMAP.md, the milestone | ☑ on `main` on 17 October 2026 (`af365177`) | [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/11) |
| 1 · The record: who is given what, by whom, and how it ends | ☑ merged on 17 October 2026; [D-116](../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md) accepted by the user | [#609](https://github.com/EmpoweredHouse/eh-os/issues/609); PR #611, PR #617 (the acceptance) |
| 1b · Where the tunnel runs: a data gateway of its own | ☑ merged on 28 October 2026 (`a6d686fa`); [D-149](../adr/0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md) accepted by the user; D-144, accepted on 23 October 2026, replaced unmerged | [#962](https://github.com/EmpoweredHouse/eh-os/issues/962); PR #1068, PR #964 (closed) |
| 2 · A managing role on every instance | ☑ merged on 29 October 2026 (`690a357f`); [D-150](../adr/0150-the-operator-makes-each-instance-s-managing-role-through-cloudnativepg-once-then-lets-go-of-its-object-so-the-roles-it-makes-stay-its-own.md) accepted by the user; taken back by step 3a (D-171) | [#1073](https://github.com/EmpoweredHouse/eh-os/issues/1073); PR #1077 |
| 3 · OpenBao issues a person's database credential | ☑ merged on 12 November 2026 (`03f92683`); [D-167](../adr/0167-the-operator-keeps-each-instance-s-managing-role-password-in-openbao-before-it-makes-the-role-and-writes-openbao-s-connection-again-from-it-never-changing-it.md) accepted by the user; taken back by step 3a (D-171) | [#1181](https://github.com/EmpoweredHouse/eh-os/issues/1181); PR #1500 |
| 1c · The record after the audit: a session's role is made as its binding's roles are | ☑ merged on 12 November 2026 (`57526060`); [D-171](../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md) accepted by the user on 12 November 2026, superseding D-150 and D-167 | [#1541](https://github.com/EmpoweredHouse/eh-os/issues/1541); PR #1549, PR #1555 (the acceptance), PR #1542 (the measurement, closed) |
| 3a · OpenBao's part out, and the managing role disarmed and dropped | ☑ merged on 13 November 2026 (`66def778`, `76a2f321`), before CI's Cluster job on them ended; Cluster run on `main` by hand | [#1558](https://github.com/EmpoweredHouse/eh-os/issues/1558); PR #1559, PR #1561 |
| 3b · Two group roles on every binding | ☑ merged on 13 November 2026 (`d5862d41`), before CI's Cluster job on it ended; Cluster run on `main` by hand | [#1565](https://github.com/EmpoweredHouse/eh-os/issues/1565); PR #1567 |
| 3c · A session's role, from an object | ☑ merged on 14 November 2026 (`0e4670b9`), before CI's Cluster job on it ended | [#1590](https://github.com/EmpoweredHouse/eh-os/issues/1590); PRs #1596, #1597, #1598 |
| 3d · The keeper | ☑ merged on 14 November 2026 (`f5e26bd7`); its keeper tests passed on CI's Cluster job, which failed in `RolloutTest` for want of CPU on its node ([#1609](https://github.com/EmpoweredHouse/eh-os/issues/1609)); [D-178](../adr/0178-the-keeper-reaches-every-pod-of-an-instance-through-a-headless-service-the-chart-writes-beside-each-cluster.md) accepted | [#1600](https://github.com/EmpoweredHouse/eh-os/issues/1600); PR #1602 |
| 4 · A session: decided, recorded, ended | ☑ merged on 16 November 2026 (`73518f0b`), Cluster passed on both pull requests | [#1606](https://github.com/EmpoweredHouse/eh-os/issues/1606); PRs #1608, #1617 |
| 5 · The data gateway | ☑ merged on 17 November 2026 (`c4125e0b`), before CI's Cluster job on it ended; [D-179](../adr/0179-ehosctl-reaches-the-data-gateway-at-data-host-with-one-websocket-per-connection-proving-its-session-with-a-self-signed-p-256-certificate-for-the-key-it-sent.md), [D-180](../adr/0180-the-data-tunnel-s-wire-is-one-package-in-ehos-tools-ehos-tunnel-that-the-data-gateway-eh-os-s-tests-and-ehosctl-share.md) and [D-181](../adr/0181-the-data-gateway-s-certificate-comes-from-a-ca-the-chart-makes-which-ehosctl-keeps-from-its-first-login-as-it-keeps-the-data-ca.md) accepted by the user | [#1623](https://github.com/EmpoweredHouse/eh-os/issues/1623); PR #1626 |
| 6 · `ehosctl db connect` and `db tunnel` (ehos-tools) | ☑ merged in ehos-tools on 17 November 2026 (`b4d751dd`) and released in [`ehosctl` 0.42.0](https://github.com/EmpoweredHouse/ehos-tools/releases/tag/v0.42.0); not yet run against a real data gateway | [EmpoweredHouse/ehos-tools#924](https://github.com/EmpoweredHouse/ehos-tools/issues/924); ehos-tools PRs [#961](https://github.com/EmpoweredHouse/ehos-tools/pull/961), [#967](https://github.com/EmpoweredHouse/ehos-tools/pull/967) |
| 7 · The console's sessions | ☑ merged on 17 November 2026 (`f302f50b`); Cluster does not run for it (no path it installs or runs) | [#1647](https://github.com/EmpoweredHouse/eh-os/issues/1647); PR #1650 |
| 8 · The closing test | ◐ `ehosctl` 0.43.0 pinned (merged 17 November 2026); the test written, points 2 and 4 to 8 passed on CI's Cluster job, points 1 and 3 wait for `ehosctl db connect` to start psql ([EmpoweredHouse/ehos-tools#976](https://github.com/EmpoweredHouse/ehos-tools/issues/976)) | [#1668](https://github.com/EmpoweredHouse/eh-os/issues/1668); PRs #1669, #1671 |
| 9 · Close the stage | ☐ | |

**Current:** step 5 is merged: the data gateway carries a person's data session to its database
at `data.<host>`, one WebSocket for each database connection, with TLS between the client and the
database inside it ([#1623](https://github.com/EmpoweredHouse/eh-os/issues/1623)). It accepts a
tunnel only from the client that holds the session's key, and its check every fifteen seconds
closes the tunnels of a session that ended or whose person lost the role binding. Its cluster
tests had not finished on CI when it merged. `ehosctl`'s commands, step 6, are released in
`ehosctl` 0.42.0, so a person reaches a session on an installation that runs the gateway; no
release of EHOS runs it yet. Step 7 is merged: an environment's tab
lists the open data sessions there and a
person's page lists their own, each ended as the API ends it
([#1647](https://github.com/EmpoweredHouse/eh-os/issues/1647)). Step 8 has started
([#1668](https://github.com/EmpoweredHouse/eh-os/issues/1668)): eh-os's tooling and its cluster
tests run `ehosctl` 0.43.0, which has `db connect` and `db tunnel`.

**Next:**

1. Step 8, the closing test ([#1668](https://github.com/EmpoweredHouse/eh-os/issues/1668)):
   `test/cluster/data_sessions_closing_test.exs`, in the full tier (PR #1671). Points 1 and 3 run
   `ehosctl db connect`, which cannot start psql: the shell of its port has no controlling
   terminal ([EmpoweredHouse/ehos-tools#976](https://github.com/EmpoweredHouse/ehos-tools/issues/976)).
   They are known defects until a release that fixes it is pinned. The full tier's "public
   certificates" shard fails on a move to another host, which the gateway CA's admission policy
   refuses ([#1673](https://github.com/EmpoweredHouse/eh-os/issues/1673)).
2. Step 6 in ehos-tools, `ehosctl db connect` and `db tunnel`
   ([EmpoweredHouse/ehos-tools#924](https://github.com/EmpoweredHouse/ehos-tools/issues/924)), is
   released in `ehosctl` 0.42.0. A session's answer names no schema, so `db connect` cannot set `search_path` until the answer
   carries `database.schema` ([#1656](https://github.com/EmpoweredHouse/eh-os/issues/1656)).
3. Before a write session reaches a person, the user decides #1075 (what a write session may
   execute), which with D-171 is a grant to the write group; and whether D-169 is amended for data
   sessions' bounded refusals (#1606). Follow-ups: #1594, #1595 (step 3c's), #1601, #1604 (step
   3d's), #1609 (CI's Cluster job's CPU), #1625 (step 5's).

## Context

Nobody but a workload reaches an application's database today, and that is by design:

- **What a binding creates** ([D-54](../adr/0054-resources-bindings-and-a-schema-with-two-roles.md),
  amended by D-63): a schema `ehos_<application>_<environment>` on a CloudNativePG `Cluster` in
  `ehos-data`, an owner role that migrates and a runtime role that reads and writes, each a
  `DatabaseRole` the operator writes (`Ehos.Operator.Binding`). The grants CloudNativePG does not
  manage are run by the grants Job, connected as the owner (`Ehos.Operator.Grants`).
- **Who holds the passwords**: the operator generates each role's password and writes it once, as a
  Secret in `ehos-data` (which it may create but not read) and its copy in the environment's
  namespace. The workload gets the runtime role's `DATABASE_URL`, its migrate init container the
  owner's ([D-56](../adr/0056-what-a-workload-is-given-at-start.md)). The governance plane never
  holds either, and no interface of EHOS returns a secret's value
  ([D-104](../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)).
- **Who can reach the instance**: each instance's network rules admit the environment namespaces on
  5432 and CloudNativePG's operator; `pg_hba` admits application roles to the `apps` database only,
  over TLS. The governance plane cannot reach it, and with D-149 it never will: a data gateway of
  its own reaches the instances for a session's tunnel, from step 5.
- **So a person's only way in** is a kubeconfig: read the Secret, `kubectl port-forward`.
  [D-87](../adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)
  calls that the platform plane, outside the product and not offered by it, and says reaching an
  application's database or port is governed: EHOS decides from the person's roles, issues a
  short-lived credential, and records the session's start and end, in a stage with its own record.
- **What there is to build on**: OpenBao 2.7.1 in the chart, its clients authenticated with their
  Kubernetes service accounts, the governance plane only writing values and the operator only
  reading them ([D-99](../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md));
  PostgreSQL 18 and CloudNativePG 1.30; two managed instances since D-108 (`shared` and `trial`, each with one database, `apps`);
  capabilities in `Ehos.Authority`'s catalogue, with a role of their own where reading is not
  administering (`ehos.log_reader`, [D-102](../adr/0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md));
  a long-lived reading through the API checked again while it lasts ([D-97](../adr/0097-the-api-follows-logs-as-server-sent-events-each-tail-checked-again-every-fifteen-seconds-and-ended-after-an-hour.md));
  `ehosctl`, an Elixir release packaged with Burrito, in ehos-tools.

## The shape, chosen on 17 October 2026

Points 1 and 2 below were changed on 12 November 2026 by [D-171](../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md); the section after this one says how.

The user chose the four questions below on 17 October 2026; step 1 records them, with what follows
from them, as D-116.

1. **A person never gets an application's roles.** Each session gets a PostgreSQL role of its own,
   named so the instance's logs show whose it was, granted reading on the schema, or writing rows
   when the person's role grants it. No session gets DDL: structure changes only
   through migrations.
2. **OpenBao's database secrets engine makes and removes those roles** (the user's choice, over
   the operator writing a `DatabaseRole` with `validUntil`). It holds a lease per credential, and
   on expiry or revocation runs statements that end the role's connections
   (`pg_terminate_backend`) and drop it. That matters because PostgreSQL's `VALID UNTIL` is checked
   only at sign-in and leaves an open connection running. The cost is a managing role on each
   instance with `CREATEROLE` and `pg_signal_backend`, which nothing has today.
3. **Both ways to use it**: `ehosctl db connect` starts `psql` with the password it was given
   and ends the session when `psql` exits; `ehosctl db tunnel` keeps the tunnel open and prints the
   connection for a client of the person's choice. The password is the person's, for one session.
4. **`ehosctl tunnel` reaches the ports an application serves**, decided by a
   capability of its own and recorded the same way. Since D-149 it is not in this stage: it waits
   for [#1070](https://github.com/EmpoweredHouse/eh-os/issues/1070).
5. **A credential lives one hour unless asked otherwise, eight at most**; the installation may set
   a lower ceiling.

What follows from those (who may open a session, the managing role on each instance, a session's
role and how it ends, OpenBao's policies, the tunnel, the network, the limits) is settled in
[D-116](../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md),
accepted on 17 October 2026. The steps below follow it; where they differ, the record wins.

## The shape, changed on 12 November 2026

[D-171](../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md) changes points 1 and 2 above and what followed from them. Point 3 stands but for who makes
the password, and points 4 and 5 stand.

1. **A session's role is one more role of its binding.** CloudNativePG makes it from a
   `DatabaseRole` the operator writes: it signs in until the session's end, within 3 connections,
   and is a member of one of two group roles of its schema, read or write. It holds no privilege
   of its own. No instance that EHOS runs has a managing role, and OpenBao makes, renews and
   drops nothing.
2. **The password stays with the person.** `ehosctl` makes it and sends what verifies it (a
   SCRAM-SHA-256 verifier). No part of EHOS holds a password, and no response carries one.
3. **A session is an object.** The governance plane decides and records a session, then writes
   an `EhosSession`; the operator makes the role from it.
4. **An end takes the role's sign-in and group first, then the role.** A keeper, a part of
   EHOS's image in `ehos-data` with no access to the cluster's API, ends the connections of a
   session past its time, with the governance plane and the operator stopped.

What the record lists as not checked is each step's to show; the steps below name it.

## Work in other repositories

- **ehos-tools**: step 6 (`ehosctl db connect`, `db tunnel`, and `doctor` checking for `psql`),
  with an issue there, and `ehosctl`'s release with them.
- **eh-os-contract**: nothing.

## The steps

Each is a few lines until it starts; its issue then holds the detail.

### 0 · This plan, the stage in ROADMAP.md, the milestone

This file; the plan's link in the roadmap's Stage 14; the stage's row in `docs/TESTING.md`; the
milestone. Ends with it on `main`.

### 1 · The record: who is given what, by whom, and how it ends

- D-116 from the shape above, with the alternatives the user turned down and why: the operator's
  `DatabaseRole` with `validUntil`; the application's own roles handed out; the instance exposed
  through the ingress with TLS passthrough (PostgreSQL 17's direct TLS negotiation makes SNI routing
  possible), which puts the database on the internet behind a password; `kubectl port-forward`,
  which D-87 rules out.
- It amends D-54 (the managing role and what the grants Job grants it), D-55 (the admission
  policy's one exception), D-99 (OpenBao's `database` mount and who may use it) and D-87 (the
  commands exist). Nothing a workload is given changes (D-56).
- It also settles what the user did not choose: how a session's role gets and loses its
  privileges without a superuser, who writes OpenBao's database configuration and roles, where the
  managing role's password is kept, the limits on sessions and connections, and what a compromised
  governance plane, operator or OpenBao gains.
- Depends on nothing. Ends with the record accepted by the user, and `docs/architecture/` updated
  in the same pull request (the `ehos-dev:architecture` skill): a new crossing, the governance plane
  to the data instances.

### 1b · Where the tunnel runs: a data gateway of its own

- D-149, amending D-116, D-26, D-31 and D-55: database sessions' tunnels run through a data gateway,
  a role of EHOS's image that holds nothing that opens the data, not the governance plane, whose rule
  (D-125) stays as it is; a client proves its session with a key of its own; production's data is
  reached only from a binding there; each instance keeps connections for its applications; a
  deployment ends the database sessions on its application × environment first.
- Cut down on 28 October 2026 to database sessions: port sessions wait for
  [#1070](https://github.com/EmpoweredHouse/eh-os/issues/1070), the instances' inventory for
  [#1071](https://github.com/EmpoweredHouse/eh-os/issues/1071).
- It replaces D-144, accepted on 23 October 2026 and never merged (#964, closed).
- The architecture's pages name the gateway as planned while the record is proposed.
- Depends on step 1. Ends with D-149 accepted by the user and merged.

### 1c · The record after the audit: a session's role is made as its binding's roles are

- An audit of steps 2 and 3 (12 November 2026) and the issues it filed, #1527 to #1541.
- A measurement on the cluster (#1542, closed unmerged), whose results are on #1541.
- [D-171](../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md), accepted by the user on 12 November 2026, superseding D-150 and D-167 and amending D-116,
  D-99, D-55, D-54, D-26, D-28 and D-149.
- Ended with the record accepted and the architecture's pages changed with it.

### 2 · A managing role on every instance

Built as written below, and taken back by step 3a: [D-171](../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md) supersedes the record it rests on.

- The operator writes the `DatabaseRole` `ehos_sessions` on each managed instance the first time it
  realises a resource binding there (`LOGIN`, `CREATEROLE`, a member of `pg_signal_backend`, a
  connection limit of 3), with a password it generates and writes once (D-116). It exists before
  the grants Job runs.
- The admission policy admits exactly that one name with exactly those attributes, and still
  refuses `createrole` and memberships on any other `DatabaseRole`.
- The grants Job also grants `ehos_sessions` the runtime role's privileges `WITH GRANT OPTION`, on
  what exists and as the owner's default privileges; and revokes `EXECUTE` on the schema's routines
  from `PUBLIC`, through the owner's global default privileges as well, granting it to the runtime
  role.
- Each instance keeps connections for its applications (D-149): `reserved_connections` set, every
  application role and `ehos_sessions` a member of `pg_use_reserved_connections` (the admission
  policy admitting exactly that membership), `authentication_timeout` at five seconds, and
  `log_connections` with `authorization`.
- The data CA's Certificate keeps its key (`rotationPolicy: Never`), and a rotation of its key
  trusts the old and new CAs side by side (D-149).
- Each instance's sessions' share (D-149): `reserved_connections` and the sessions' share per
  instance in the chart, which refuses an instance whose slots do not fit `max_connections`;
  `max_prepared_transactions` at 0.
- Tests: the Job's statements and the admission policy (unit); on the cluster, `ehos_sessions` can
  make a role, grant it `SELECT` on a schema, end its connection and drop it after it made a large
  object; a role it makes cannot create a table or call a function a later migration made; the
  application still calls its own.
- Depends on step 1. Ends with every binding, old and new, granting `ehos_sessions`.

### 3 · OpenBao issues a person's database credential

Built as written below, and taken back by step 3a: [D-171](../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md) supersedes the record it rests on.

- How OpenBao gets `ehos_sessions`'s password, which D-150 left open: D-167 (proposed) has the
  operator write it first to a KV path of its own in OpenBao, create the Secret from it, and write
  OpenBao's connection from it whenever the connection is missing; the password never changes. An
  instance made by 0.23.0 to 0.28.0 has no copy until the installation's administrator makes one.
- OpenBao's `database` mount: one connection per managed instance, written by the operator, and two
  roles per binding, `<schema>_read` and `<schema>_write`, with D-116's statements; default lifetime
  one hour, eight at most, the installation's ceiling in `dataAccess.maxSessionTtl`.
- What `<schema>_write` may execute (#1075) is the user's decision; its statements follow it.
- The mounts and policies (D-116's and D-167's), in `initialize` for a new installation and as an
  upgrade step through `ehos-admin` for an existing one, written in `docs/INSTALLING.md`.
- OpenBao's egress to `ehos-data` on 5432, one rule of the chart's admitting it to every instance,
  and the data CA mounted in OpenBao's pod.
- A binding's removal (#652), and an expiring ephemeral environment (D-133), hold until its two
  OpenBao roles are removed and OpenBao has taken the revocation of its leases, which OpenBao then
  finishes and retries by itself.
- Tests: the chart's (mounts, policies, network); the operator's (the order of the writes, the
  recovery, the removal); on the cluster, a credential works, works no more after its lease is
  revoked with its open connection gone, also after it made a large object; a torn-down binding's
  leases are revoked and its OpenBao roles removed.
- Depends on step 2. Ends with D-167 accepted and the Cluster job passing.

### 3a · OpenBao's part out, and the managing role disarmed and dropped

- **Before 0.29.0 is released.** Step 3 is in no release, so what it added goes from `main`
  with no step for an installation: OpenBao's `database` and `ehos-operator` mounts, the
  additions to the three policies, the ConfigMap of policies for an upgrade, OpenBao's way to
  `ehos-data` and the data CA in its pod, `Ehos.Cluster.SessionStore`, the operator's
  `Sessions` and its `SessionsReady` condition, what `docs/INSTALLING.md` says of them, and
  `test/cluster/session_credentials_test.exs`. Its changelog lines under "Unreleased" go with
  it. The chart's `dataAccess.maxSessionTtl` stays: it is the ceiling that step 3c's admission
  rule reads. A development cluster that ran step 3 from `main` removes the two mounts by hand;
  the issue has the commands.
- **The managing role, which is released** (from 0.24.0). For every `Cluster` in `ehos-data`,
  bound or not, the operator makes `ehos_sessions`'s object once more: without login, without
  `createrole`, without a membership, its password removed, dropped with its object.
  CloudNativePG's apply disarms the role. Each binding's grants Job revokes, where the role
  exists, what it granted to `ehos_sessions` and the default privileges for it; the operator
  deletes the object once every binding on the instance has run it, and CloudNativePG drops the
  role.
- **Once, for each `Cluster`.** When the role is dropped, or was never there, the operator marks
  the instance with its `Cluster`'s uid, as step 2 marked it, and makes the object no more for
  that uid. A `Cluster` made again or restored from a backup has another uid, and is disarmed
  again. The operator watches `Cluster` in `ehos-data` for this, which it may already list, and
  tries a refusal or an instance that is not ready again on a timer of its own, since no
  deployment's pass covers an instance with no deployment. It says what it waits for in a
  condition.
- **Where the drop is refused.** A schema kept from a removed deployment has no Job. The
  operator keeps the disarmed role's object there, so the role stays disarmed, reports the
  instance, and the guide gives the installation administrator the statement.
- **The Secret** `ehos-sessions-<instance>` holds a password no role has any more. The guide
  says to delete it, for every instance.
- **The admission policy** admits `ehos_sessions` only disarmed, and the change from step 2's
  shape to that one; it no longer admits step 2's.
- **What stays from step 2:** `EXECUTE` taken from `PUBLIC` on a schema's routines, the reserved
  connections and the sessions' share, `authentication_timeout`, `log_connections`, and the data
  CA's rotation.
- **The threat model's** rows for the governance plane and OpenBao, for the operator and OpenBao
  about people's sessions, and for OpenBao and the data instances, change in this step's pull
  request.
- To show, which the record lists as not checked: that the revocation leaves `ehos_sessions`
  with nothing that refuses its drop, a session's role left by a test among them.
- Tests: the chart's (no `database` mount, no policy that names it, no rule from OpenBao to
  `ehos-data`). On the cluster, as the operator's account, `ehos_sessions` in step 2's shape is
  refused, and the change from that shape to the disarmed one is admitted. On the cluster, after an upgrade from 0.28.0: `ehos_sessions` cannot sign in, make a
  role or end a connection on any instance, one with no binding among them; no role but the
  instance's own holds `CREATEROLE`; an instance whose bindings all ran their grants has no
  `ehos_sessions`; one with a kept schema keeps it disarmed and says so.
- The issues: #1528 to #1534, #1537, #1185, #1501, #1502 and #1511 have nothing left. #1186
  keeps its part on the operator's logins to OpenBao for secrets. #1536 moves to step 3b.
- Depends on step 1c. Ends with the Cluster job passing, and 0.29.0 free to be released.

### 3b · Two group roles on every binding

- For each binding the operator writes two more `DatabaseRole`s, `<schema>_read` and
  `<schema>_write`: no login, no password, no certificate, no membership, kept as the binding's
  roles are, and dropped with them where the binding's roles are (D-100). The admission policy
  admits a group only so, and an application's role is still refused a group in its `inRoles`.
- The grants Job grants `USAGE` on the schema and `SELECT` on its tables and sequences to both,
  and `INSERT`, `UPDATE`, `DELETE` and the sequences' `USAGE` to the write group, on what exists
  and by default. It grants nothing `WITH GRANT OPTION`.
- #1536: the grants Job's name carries its instance's `Cluster`'s uid, so an instance made again
  under its name is granted again, the groups too.
- #1075, once the user decides it, is a grant to the write group here.
- Tests: the Job's statements (unit). On the cluster, as the operator's account, a group with a
  login or a membership, and an application's role with a group, are each refused. On the
  cluster, a role made a member of a group reads its schema and, for the write group, writes its
  rows, and can neither create a table or a temporary table, use another application's schema,
  nor call a function the migrations made (P-3).
- Depends on step 3a. Ends with every binding, old and new, having its two groups.

### 3c · A session's role, from an object

- **The kind.** `EhosSession`, in `ehos-system` (D-28 amended): the application × environment,
  the level, the role's name, the verifier, the session's public key (D-149), its end. A role's
  name is `ehos_s_` and 20 characters of `[a-z0-9]`, and every rule and query matches it whole.
  Its schema refuses a verifier that is not exactly one, a line's end after it and unpadded
  base64 among what it refuses, and its verifier never changes. The operator may read the kind
  and write its status. The governance plane gets the right to write it in step 4, with the
  checks and the record: until then only a test writes one, with the cluster's own access.
- **The operator realises it** on a managed instance: a Secret with the verifier, then a
  `DatabaseRole` with `login`, `validUntil`, a connection limit of 3 and `inRoles` one group of
  the binding's schema, dropped with its object. It watches sessions' `DatabaseRole`s in
  `ehos-data`, by their label, where it watches none today, and says in the session's status
  when CloudNativePG has applied the role and when it has dropped it.
- **Its end.** The operator changes the object to no login, no group and `validUntil` that
  moment; once CloudNativePG has applied it, it deletes the object, then the Secret. A removal
  of a deployment ends its binding's sessions this way first; what such a removal waits for
  where a session's object stays `Terminating` is said here (#1187). A session's role whose
  `EhosSession` is gone is ended the same way: the operator compares the two when it starts and
  when one is deleted.
- **The admission policy**: a session's name, in the object and the Secret named for it, exactly
  one group of the schema its label names, no other attribute, a lifetime of at most the
  installation's ceiling from its creation, and no change but that of its end.
- **The wait.** Find why one apply in four waited 30 seconds in #1542. The likely cause is in
  D-171's consequences. The operator touches an object whose status says its Secret could not
  be read, a bounded number of times.
- To show, which the record lists as not checked: an update through the admission policy, bound
  to the operator's account; that CloudNativePG applies an end as the record needs; sessions
  opened at once, signed in from outside the instance's pod; how a replaced Secret of a live
  session is noticed.
- Tests: on the cluster, #1542's cases moved here, and D-171's Confirmation for the role, its
  end and the admission policy; an `EhosSession` with a value that is not a verifier, and a
  change of its verifier, are each refused; the governance plane's account is refused a write
  of the kind; the role holds exactly the verifier sent; a new statement of an
  ended session's role, and of a connection whose role was dropped, is refused; the time from an
  `EhosSession` to the first sign-in for 50 written at once, with none past 2 seconds, recorded
  on the issue.
- Depends on step 3b. Ends with a session's role made and ended from an object a test writes.

### 3d · The keeper

- **The part.** `EHOS_ROLE=keeper` (D-26 amended): a Deployment in `ehos-data` that the chart
  writes, with no listener and no service account's token. It holds one connection to every pod
  of each managed instance, each with a bounded wait so that one pod that hangs holds no other,
  and every few seconds ends there each backend of a session's role
  past its `rolvaliduntil` or without login, and each backend whose role is gone.
- **Its role.** `ehos_keeper`, whose object the operator writes on each instance and nothing
  else writes: a member of `pg_signal_backend` and `pg_use_reserved_connections`, within the 3
  connections `ehos_sessions` had, no password, a certificate CloudNativePG issues. `pg_hba`
  admits it with that certificate from the keeper's pods and refuses it from anywhere else. The
  admission policy holds the object whole, admits no second object that names the role or asks
  for its certificate, and never lets it be deleted. The role holds what `ehos_sessions` did not
  need (#1527): the right to end any connection but a superuser's.
- **What an ended role owns.** When a session's object stays `Terminating` because its role owns
  something, the operator adds that role, by then without login or group, to `ehos_keeper`'s
  `inRoles`; the keeper runs `DROP OWNED BY`; the operator takes the name out again before the
  role is dropped and before it adds another. One that fails is said in the session's status,
  and does not hold the others for good.
- **The network**: the keeper's pods to the instances' pods on 5432, and a headless Service per
  instance that gives the keeper every pod's address
  ([D-178](../adr/0178-the-keeper-reaches-every-pod-of-an-instance-through-a-headless-service-the-chart-writes-beside-each-cluster.md)).
  Whether sessions get reserved connections is step 4's (#1600).
- **The threat model** gains the keeper's crossing to the instances, and the operator's writing
  of sessions' roles, in this step's and step 3c's pull requests.
- To show, which the record lists as not checked: `pg_hba` by `podSelectorRefs`; the certificate
  from `clientCertificate`; how the keeper reaches every pod of an instance with more than one,
  with no access to the cluster's API; what a backend keeps after its role's end; the keeper
  dropping what a role owns, default privileges among it.
- Tests, on the cluster:
  - a session's connection is ended at its time with the governance plane, the operator and
    OpenBao scaled to nothing, and a new sign-in is refused
    ([#1538](https://github.com/EmpoweredHouse/eh-os/issues/1538)), also for a connection to a
    standby;
  - `ehos_keeper` cannot read a schema or sign in from another pod, and ends an expired session
    while sessions hold every connection the instance does not reserve;
  - a connection that took its group on, an open cursor, an open transaction and a backend whose
    role is gone are each ended within the keeper's interval;
  - a session whose role made a large object or set default privileges is dropped, and the
    keeper could read no schema meanwhile;
  - as the operator's account, `ehos_keeper` with a group or an application's role, without one
    of its two predefined roles or its certificate, in a second object, and its deletion, are
    each refused.
- Depends on step 3c. Ends with the Cluster job passing.

### 4 · A session: decided, recorded, ended

- `Ehos.DataAccess` (name decided on the issue): opening a session checks, in D-116's order, that
  the principal is a person, the capability for the application × environment, one open database
  session per person there and the instance's limit; refuses a value that is not, whole, a verifier; keeps the session (person,
  application, environment, level, role's name, opened, expires, ended and why) and records it;
  writes its `EhosSession` (step 3c); and answers once the operator says the role is applied.
  It waits a bounded time for that, longer than CloudNativePG's 30 seconds, outside the lock
  that opening takes and outside any transaction, and one watch serves every request that
  waits; past it the session is ended, recorded so, and the request refused. It asks OpenBao
  nothing, and holds no password. One function behind the console, `/api/v1` and `ehosctl`.
- A limit on how many sessions a person opens in an hour, which no record holds yet: the issue
  decides it, and a session ended by the wait counts in it. Each opening costs the instance a
  reconcile of its roles.
- Ending a session sets its object's end, and records it. The governance plane removes its own
  copy of the verifier then, and deletes the object once the operator says the role is dropped.
  The instance's limit counts a session until its object is gone, so objects that are never
  dropped do not grow without bound.
- The governance plane's `Role` gains the right to write `EhosSession`, here and not before. The
  threat model's row for the governance plane and the cluster changes in this step's pull
  request.
- The data capabilities in `Ehos.Authority`'s catalogue (`ehos.data.read`, `ehos.data.write`) and
  the roles that hold them (D-116, without the port ones, which wait for #1070), with
  `ehos.data.write` holding only at one application × environment; audit actions
  `data.session.open` and `data.session.end`; ending a session for its person or whoever holds
  `ehos.role_binding.manage` there. Each new capability implies `ehos.console.use`, as every EHOS
  capability does (D-131).
- Opening a session waits for a role binding being removed and reads the person again under that
  lock, as issuing a credential does (#553).
- `ehos.data.read` and `ehos.data.write` in a production environment only from a binding at that
  application × that environment, for every role (D-149).
- A session refused past its instance's sessions' share (D-149). The chart checks
  `sessionConnections` but does not pass it on yet: add it to `ehos.dataResourcesSettings` in
  `_helpers.tpl` and to `Ehos.Resources.settings/1`, which reads only an entry's name, kind,
  provider and version today.
- D-31's check that a binder holds what they bind, and what the bindings page offers, counting the
  binder's roles at a wider scope before the production exception, so an administrator can bind
  these roles at a production environment.
- A session's key (D-149): the public half `ehosctl` sends when it opens a session, kept with it
  and written into its object.
- A deployment refuses new database sessions on its application × environment under the lock that
  opening one takes, and ends the open ones (D-149). A session's locks last until the keeper has
  ended its connections, so what the deployment waits for, and how it knows, is decided on the
  issue. A session written while a removal runs is ended under the same lock (#1535).
- A session on a resource outside the installation is refused, saying so. D-170
  keeps it so: a person reaches such a database by its provider's means.
- `/api/v1` routes to open, list and end sessions, and their rows in `docs/ehosctl.md`, which the
  router's test holds.
- Tests: granted and refused at each scope, and refused for an agent; the limits, the hourly one
  among them; a refused request writes no object; an ended session's role loses its sign-in and
  group; a role that is not applied in time ends its session; nothing kept, returned or logged
  is a password, and a request that sends one, or a verifier with a line's end after it or in
  unpadded base64, is refused; the time from the request to the first sign-in for 50 sessions opened at once
  through the API, with none past 2 seconds, recorded on the issue.
- Depends on step 3d.

### 5 · The data gateway

- `EHOS_ROLE=gateway` (D-26 amended): a Deployment in `ehos-system`, its own address passed through
  on the HTTPS entry point with the PROXY header, its own certificate; no database connection, no
  OpenBao, no Kubernetes API access.
- One endpoint over `wss`: a WebSocket per TCP connection, opened with a TLS client certificate for
  the session's key and the session's identifier, piped to the instance the governance plane
  resolves; checked every fifteen seconds; open tunnels kept and new ones refused while the
  governance plane is silent; closes reported until acknowledged; requests without a certificate
  refused before any call, and bounded per source and in all; each tunnel's open and close logged.
- The governance plane's internal listener: TLS from a CA the chart names, its own pool and
  concurrency limit, the gateway taken by its projected service-account token for its account by
  name (`TokenReview` or the issuer's keys, chosen on the issue); it counts each session's open
  WebSockets.
- The network rules: the gateway's (DNS, the internal listener, the instances on 5432); the ingress
  controller's gaining the gateway's port; the gateway admitting the ingress controller alone; the
  instances admitting the gateway on 5432; the internal listener admitting the gateway. D-125's rule
  is unchanged.
- The threat model gains the gateway's crossings in this step's pull request.
- Tests: D-149's Confirmation.
- Depends on step 4.

### 6 · `ehosctl db connect` and `db tunnel` (ehos-tools)

- `ehosctl db connect <app> --env E [--write] [--ttl D]`: makes a password from the system's
  random source, as text, and its SCRAM-SHA-256 verifier with a salt of its own; opens a session
  with the verifier; listens on a local port; starts `psql` with the connection as libpq
  variables and the password in a temporary password file only the person can read, which it
  removes when it exits, and at its next start one that a kill left behind; and ends the session when `psql` exits or the tunnel closes.
  `ehosctl` sends the password to no part of EHOS (D-171). The password's length and the
  verifier's parameters are named on the issue.
- `ehosctl db tunnel <app> --env E [--write] [--ttl D]`: the same tunnel, kept open until
  interrupted, printing the connection (host, port, `hostaddr`, user, the password it made, the
  CA's path, when it expires) for another client.
- A session's timeouts and `search_path` are set for the connection: `db connect` gives `psql`
  `options` with the schema as `search_path`, a statement cut at 5 minutes, a lock wait at 5
  seconds and an idle transaction at 1 minute, and `db tunnel` prints them. CloudNativePG's
  object cannot set them on the role (D-171).
- `ehosctl` keeps the data CA from the first login to an installation on a machine, beyond logging
  out, refuses a session naming another, and takes a new one only when the person types its
  fingerprint, given by the installation administrator outside EHOS.
- `ehosctl` makes a key pair per session, keeps the private half in memory, and opens each tunnel at
  the gateway's address over `wss` with a client certificate for it; nothing it sends is a secret.
- `db connect` gives `psql` `host` and `hostaddr` apart, `sslmode=verify-full`, `sslrootcert`,
  `channel_binding=require` and `require_auth=scram-sha-256`. `db tunnel` prints `sslmode=verify-ca`,
  `sslrootcert` and channel binding required, in each client family's own words
  (`channelBinding=require` for JDBC), for clients that cannot give a name apart from the address,
  and says a client must verify the CA and enforce channel binding (libpq 13+, pgjdbc 42.7.12+).
- `doctor` checks for `psql` and that the libpq it uses is 16 or later, for `require_auth`. A WebSocket client from a maintained library (Mint.WebSocket is the
  candidate), named on the issue.
- Depends on step 5's routes. Ends with `ehosctl` released with them.

### 7 · The console's sessions

- On an application × environment's page: its open sessions (who, which kind, since when, until
  when), and ending one for whoever may; the person's own sessions on their page.
- Depends on step 4.

### 8 · The closing test

On the local cluster, in `test/cluster/`:

1. a person bound `ehos.data.read` on an application in an environment opens a session with the
   released `ehosctl`, selects, and is refused an insert;
2. a person without it is refused, and no object is written; one bound on another environment is
   refused this one;
3. a person bound `ehos.data.write` inserts, and cannot create a table;
4. a session's credential stops working when it expires, with the governance plane and the
   operator stopped: the keeper ends the open connection and a new sign-in is refused, also for a
   session whose role made a large object;
5. a session ended from the console closes its tunnel, and a new statement over a connection
   still open is refused;
6. a client other than `psql`, through `ehosctl db tunnel`, selects with channel binding enforced;
7. every opening, refusal and end is in the audit record, and nothing EHOS keeps, returns or logs
   is a password;
8. no instance has a role that holds a privilege on more than one schema, but the instance's own.

**It ends** when the Cluster job passes and the stage's row in `docs/TESTING.md` holds.

### 9 · Close the stage

The evidence record from the milestone's closing comments, the roadmap's status line, and the
milestone closed.

## Not in this stage

- Recording what a session ran (`pgaudit`, or a protocol-aware proxy): the roadmap's "not yet".
- A break-glass path for the installation administrator's access to the cluster (D-87's revisit).
- A database EHOS does not manage, a client's own: its managing role is that client's to give.
- Approval before a session, or a reason asked for one: a later decision if production asks for it.

## Risks

- **A new component on a public address.** The data gateway reaches every instance's 5432 and
  serves one endpoint to the internet; it holds no password, no key and no OpenBao access, and a
  gateway taken over can deny an instance with connections that never sign in.
  The governance plane reaches no instance (D-149).
- **A role on every instance that ends connections.** The keeper's role can end any connection
  on its instance but a superuser's, the applications' and replication's too. It holds no
  privilege on a schema, has no password, and signs in from the keeper's pods alone (D-171).
- **A wait nobody has explained.** One session in four waited 30 seconds for its role in #1542.
  Step 3c built the touch that ends it; D-177 sets how long a session may wait.
- **What an open connection keeps.** After a session's end, a connection that took its group
  on, an open cursor and an open transaction keep what they had until the keeper ends them.
- **An early end is slower than a tunnel's close.** Ending a session, or a person losing the
  right, closes the tunnel within fifteen seconds (D-149); the role's end waits for the operator
  and CloudNativePG. A connection from an environment's pod passes no tunnel.
- **A password EHOS did not make.** A client that is not `ehosctl` may send the verifier of a
  weak password, which whoever reads the object or the Secret can guess.
- **What a session leaves.** A large object or a default privilege made after `SET ROLE` to the
  session's group belongs to the group and stays; nothing removes it.
- **A released step taken back.** Step 2's managing role is on every instance of an
  installation from 0.24.0. Step 3a disarms it everywhere and drops it where it can; where a
  schema stays from a removed deployment, the installation administrator drops it.
- **Connections an instance has to give.** D-149 keeps the applications' connections from sessions
  and bounds sessions to a share per instance, but whether the applications' own fit among
  themselves is [#536](https://github.com/EmpoweredHouse/eh-os/issues/536), open; changing the
  reserved slots restarts the instance. The test of a session's role fails now and then for
  want of a slot, with no cause found
  ([#1158](https://github.com/EmpoweredHouse/eh-os/issues/1158)).
- **A session holds what its person chooses to.** Its timeouts are the connection's to override,
  so an open transaction can block a migration until the session ends; a deployment ends the
  sessions on its application × environment first (D-149), and step 4's limits bound the rest.
- **Long-lived connections through the gateway.** A tunnel holds a gateway's connection for up to
  eight hours; step 5 bounds how many, and a deployment of the gateway ends them, which `ehosctl`
  reports. A deployment of the console does not.
