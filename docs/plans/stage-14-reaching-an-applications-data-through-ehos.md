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
| 2 · A managing role on every instance | ☑ merged on 29 October 2026 (`690a357f`); [D-150](../adr/0150-the-operator-makes-each-instance-s-managing-role-through-cloudnativepg-once-then-lets-go-of-its-object-so-the-roles-it-makes-stay-its-own.md) accepted by the user | [#1073](https://github.com/EmpoweredHouse/eh-os/issues/1073); PR #1077 |
| 3 · OpenBao issues a person's database credential | ☑ merged on 12 November 2026 (`03f92683`); [D-167](../adr/0167-the-operator-keeps-each-instance-s-managing-role-password-in-openbao-before-it-makes-the-role-and-writes-openbao-s-connection-again-from-it-never-changing-it.md) accepted by the user | [#1181](https://github.com/EmpoweredHouse/eh-os/issues/1181); PR #1500 |
| 4 · A session: decided, recorded, ended | ☐ | |
| 5 · The data gateway | ☐ | |
| 6 · `ehosctl db connect` and `db tunnel` (ehos-tools) | ☐ | |
| 7 · The console's sessions | ☐ | |
| 8 · The closing test | ☐ | |
| 9 · Close the stage | ☐ | |

**Current:** the stage started on 23 October 2026, Stage 8 and Stage 16 being closed. Its plan was
read that day against what changed after D-116 (D-117 to D-139, and the code since): the shape
holds, and one thing collided. D-125, accepted after D-116, lets the governance plane connect only to
what its rule names, which leaves out the data instances and the applications' pods the tunnel
reaches. Step 1b (#962) answers it with D-149, accepted on 28 October 2026: a data gateway of its own carries the
tunnels, and D-144, accepted on 23 October 2026 and never merged, is replaced (#962 says why). What
the reading found for the other steps is written into them below. Step 2, the managing role on every instance, is the first with code, merged on 29 October 2026. Step 3, OpenBao's credential, merged on 12 November 2026.

**Next:**

1. Step 4, a session decided, recorded and ended: open its issue, then read its section below
   against what step 3 built.
2. Before a write session reaches a person, the user decides #1075 (what a write session may
   execute), or leaves it as D-116 wrote it.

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

### 2 · A managing role on every instance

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

### 4 · A session: decided, recorded, ended

- `Ehos.DataAccess` (name decided on the issue): opening a session checks, in D-116's order, that
  the principal is a person, the capability for the application × environment, one open database
  session per person there and the instance's limit; asks OpenBao for the credential and renews it
  for a longer lifetime; keeps the session (person, application, environment, level,
  role's name, lease, opened, expires, ended and why) and records it; ending it revokes the lease.
  One function behind the console, `/api/v1` and `ehosctl`.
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
- A session's key (D-149): the public half `ehosctl` sends when it opens a session, kept with it.
- A deployment refuses new database sessions on its application × environment under the lock that
  opening one takes, ends the open ones, and is stopped by a revocation OpenBao reports failed
  (D-149).
- `/api/v1` routes to open, list and end sessions, and their rows in `docs/ehosctl.md`, which the
  router's test holds.
- Tests: granted and refused at each scope, and refused for an agent; the limits; a refused request
  asks OpenBao nothing; an ended
  session's lease is revoked; nothing returned or logged carries the password but the one response
  that opens the session.
- Depends on step 3.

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
- Tests: D-149's Confirmation.
- Depends on step 4.

### 6 · `ehosctl db connect` and `db tunnel` (ehos-tools)

- `ehosctl db connect <app> --env E [--write] [--ttl D]`: opens a session, listens on a local port,
  starts `psql` with the connection as libpq variables and the password in a temporary password file
  only the person can read, and ends the session when `psql` exits or the tunnel closes.
- `ehosctl db tunnel <app> --env E [--write] [--ttl D]`: the same tunnel, kept open until
  interrupted, printing the connection (host, port, `hostaddr`, user, password, the CA's path, when
  it expires) for another client.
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
2. a person without it is refused, and asks OpenBao nothing; one bound on another environment is
   refused this one;
3. a person bound `ehos.data.write` inserts, and cannot create a table;
4. a session's credential stops working when it expires: the open connection is ended and a new
   sign-in is refused, also for a session whose role made a large object;
5. a session ended from the console closes its tunnel;
6. a client other than `psql`, through `ehosctl db tunnel`, selects with channel binding enforced;
7. every opening, refusal and end is in the audit record, without the password.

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
  The governance plane passes a credential once, and reaches no instance (D-149).
- **A privileged role on every instance.** The managing role can read and write every schema on its
  instance, create roles and end connections. Its password is in a Secret in `ehos-data` and in
  OpenBao, and whoever can write OpenBao's database roles can have it run any statement within that
  (D-116's consequences).
- **Connections an instance has to give.** D-149 keeps the applications' connections from sessions
  and bounds sessions to a share per instance, but whether the applications' own fit among
  themselves is [#536](https://github.com/EmpoweredHouse/eh-os/issues/536), open; changing the
  reserved slots restarts the instance.
- **A session holds what its person chooses to.** Its timeouts can be overridden, so an open
  transaction can block a migration until the session ends; a deployment ends the sessions on its
  application × environment first (D-149), and step 4's limits bound the rest.
- **Long-lived connections through the gateway.** A tunnel holds a gateway's connection for up to
  eight hours; step 5 bounds how many, and a deployment of the gateway ends them, which `ehosctl`
  reports. A deployment of the console does not.
