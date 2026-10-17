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
| 1 · The record: who is given what, by whom, and how it ends | ◐ started on 17 October 2026 | [#609](https://github.com/EmpoweredHouse/eh-os/issues/609) |
| 2 · A managing role on every instance | ☐ | |
| 3 · OpenBao issues a person's database credential | ☐ | |
| 4 · A session: decided, recorded, ended | ☐ | |
| 5 · The tunnel through EHOS | ☐ | |
| 6 · `ehosctl db connect`, `db tunnel` and `tunnel` (ehos-tools) | ☐ | |
| 7 · The console's sessions | ☐ | |
| 8 · The closing test | ☐ | |
| 9 · Close the stage | ☐ | |

**Current:** step 1 (#609), started on 17 October 2026: D-116 is being written from the choices
the user made that day. Stage 8 is still in progress (its step 6); Stage 14 builds no code before
the record is accepted.

**Next:**

1. Step 1 (#609): D-116 proposed with the architecture pages, for the user to accept.
2. Step 2: the managing role on every instance, once D-116 is accepted.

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
  over TLS. The governance plane cannot reach it.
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
3. **Both ways to use it**: `ehosctl db connect` starts `psql` with the password in its environment
   and ends the session when `psql` exits; `ehosctl db tunnel` keeps the tunnel open and prints the
   connection for a client of the person's choice. The password is the person's, for one session.
4. **`ehosctl tunnel` reaches any port the application's `ehos.yaml` declares**, decided by a
   capability of its own and recorded the same way.
5. **A credential lives one hour unless asked otherwise, eight at most**; the installation may set
   a lower ceiling.

What follows from those, for the record to settle:

- **Capabilities**: `ehos.data.read` (`SELECT`), `ehos.data.write` (`SELECT`, `INSERT`, `UPDATE`,
  `DELETE`) and `ehos.port.reach`, bindable per application and per application × environment, so
  writing in production is granted for production. Whether they come in roles of their own
  (`ehos.data_reader`, `ehos.data_writer`) as `ehos.log_reader` does, and whether
  `ehos.administrator`, which holds every capability today, should hold these, is decided in the
  record: D-102's platform operator reads no application's logs.
- **The path**: the person's client speaks TLS to the instance through a WebSocket tunnel ehosctl
  opens to EHOS's API, which pipes bytes to the instance's service. EHOS sees ciphertext, not
  queries: libpq verifies the instance's certificate with `host=<service name>`,
  `hostaddr=127.0.0.1` and `sslmode=verify-full`, against the data CA EHOS returns (it is not a
  secret). The instance's network rules admit the governance plane's server, and an environment's
  admit it on the ports its applications declare.
- **The credential passes through the governance plane once**: it asks OpenBao for it and returns
  it to the person. That amends D-99 (the governance plane gets one read path, `database/creds`,
  per role) and is stated beside D-104 and [D-115](../adr/0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md):
  a compromised governance plane could mint itself a credential, which reaches no more than it
  already reaches.
- **How a session ends**, three ways, any one enough: the tunnel closes when the client exits, when
  the credential expires, or when a check every fifteen seconds (as D-97's tail) finds the person no
  longer holds the capability; OpenBao's lease is revoked then too; and `VALID UNTIL` refuses a new
  sign-in after expiry even if both fail.

## Work in other repositories

- **ehos-tools**: step 6 (`ehosctl db connect`, `db tunnel`, `tunnel`, and `doctor` checking for
  `psql`), with an issue there, and `ehosctl`'s release with them.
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
- What it must settle that the user did not: who creates the group roles so that the managing role
  holds `ADMIN OPTION` on them (PostgreSQL 16 and later let a `CREATEROLE` role grant only roles it
  administers), who writes OpenBao's database configuration and roles (proposed: the operator,
  reconciling the binding, as it writes the `DatabaseRole`s), how the managing role's password gets
  to OpenBao and is then rotated by OpenBao so nobody else knows it (`rotate-root`), the dynamic
  role's name, connection limit, `search_path` and, for reading, `default_transaction_read_only`.
- Depends on nothing. Ends with the record accepted by the user, and `docs/architecture/` updated
  in the same pull request (the `ehos-dev:architecture` skill): a new crossing, the governance plane
  to the data instances.

### 2 · A managing role on every instance

- The operator writes the `DatabaseRole` `ehos_sessions` on each managed instance the first time it
  realises a binding there (`LOGIN`, `CREATEROLE`, a member of `pg_signal_backend`, a connection
  limit of 5), with a password it generates and writes once (D-116). It exists before the grants
  Job runs.
- The admission policy admits exactly that one name with exactly those attributes, and still
  refuses `createrole` and memberships on any other `DatabaseRole`.
- The grants Job also grants `ehos_sessions` the runtime role's privileges `WITH GRANT OPTION`, on
  what exists and as the owner's default privileges.
- Tests: the Job's statements and the admission policy (unit); on the cluster, `ehos_sessions` can
  make a role, grant it `SELECT` on a schema, end its connection and drop it, and a role it makes
  cannot create a table.
- Depends on step 1. Ends with every binding, old and new, granting `ehos_sessions`.

### 3 · OpenBao issues a person's database credential

- OpenBao's `database` mount: one connection per managed instance, written by the operator with
  `ehos_sessions`'s password, and two roles per binding, `<schema>_read` and `<schema>_write`, with
  D-116's statements; default lifetime one hour, eight at most, the installation's ceiling in
  `dataAccess.maxSessionTtl`.
- The policies D-116 lists, in `initialize` for a new installation and as an upgrade step through
  `ehos-admin` for an existing one, written in `docs/INSTALLING.md`.
- OpenBao's egress to `ehos-data` on 5432, the instances admitting it, and the data CA mounted.
- Tests: the chart's (the policies, the network rules); on the cluster, a credential works, works no
  more after its lease is revoked, and its open connection is gone; a torn-down binding's leases are
  revoked and its OpenBao roles removed.
- Depends on step 2. Ends with the Cluster job passing.

### 4 · A session: decided, recorded, ended

- `Ehos.DataAccess` (name decided on the issue): opening a session checks the capability for the
  application × environment, asks OpenBao for the credential, keeps the session (person,
  application, environment, kind, level, lease, opened, expires, ended and why) and records it;
  ending it revokes the lease. One function behind the console, `/api/v1` and `ehosctl`.
- The capabilities in `Ehos.Authority`'s catalogue and the roles the record names; audit actions
  for a session opened, refused and ended (`data.session.*`, names on the issue).
- `/api/v1` routes to open, list and end sessions, and their rows in `docs/ehosctl.md`, which the
  router's test holds.
- Tests: granted and refused at each scope; a refused request asks OpenBao nothing; an ended
  session's lease is revoked; nothing returned or logged carries the password but the one response
  that opens the session.
- Depends on step 3.

### 5 · The tunnel through EHOS

- A WebSocket endpoint on the governance plane's server that pipes bytes between an open session
  and its target, the database's service or an application's declared port; one tunnel per session,
  a bound on how many a server holds.
- Checked again every fifteen seconds, and closed at expiry, when the session is ended from
  anywhere (across replicas through PubSub), or when the person loses the capability; each close
  ends the session with its reason.
- The network rules: the data instances admit the governance plane's server on 5432; an
  environment admits it on the ports its applications declare (the operator writes both).
- Tests: bytes pass both ways; the tunnel closes at expiry and on revocation; a session cannot be
  used by another person; a port the application does not declare is refused.
- Depends on step 4.

### 6 · `ehosctl db connect`, `db tunnel` and `tunnel` (ehos-tools)

- `ehosctl db connect <app> --env E [--write] [--ttl D]`: opens a session, listens on a local port,
  starts `psql` with the connection as libpq variables and the password in `PGPASSWORD`, and ends the
  session when `psql` exits or the tunnel closes.
- `ehosctl db tunnel <app> --env E [--write] [--ttl D]`: the same tunnel, kept open until
  interrupted, printing the connection (host, port, `hostaddr`, user, password, the CA's path, when
  it expires) for another client.
- `ehosctl tunnel <app> --env E --port P [--local L]`: a declared port of the application.
- `doctor` checks for `psql`. A WebSocket client from a maintained library (Mint.WebSocket is the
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
   sign-in is refused;
5. a session ended from the console closes its tunnel;
6. `ehosctl tunnel` reaches a declared port and is refused an undeclared one;
7. every opening, refusal and end is in the audit record, without the password.

**It ends** when the Cluster job passes and the stage's row in `docs/TESTING.md` holds.

### 9 · Close the stage

The evidence record from the milestone's closing comments, the roadmap's status line, and the
milestone closed.

## Not in this stage

- Recording what a session ran (`pgaudit`, or a protocol-aware proxy): the roadmap's "not yet".
- A break-glass path for the operator's kubeconfig (D-87's revisit).
- A database EHOS does not manage, a client's own: its managing role is that client's to give.
- Approval before a session, or a reason asked for one: a later decision if production asks for it.

## Risks

- **A new crossing.** The governance plane, the most exposed component, reaches the data instances'
  port for the first time, and passes a credential once. The record states what it adds to D-115's
  threat model; step 5's tests hold that a session serves only its person and its target.
- **A privileged role on every instance.** The managing role can create roles and end connections.
  Its password is OpenBao's alone after rotation, and its statements are in the chart, reviewed.
- **Group-role administration in PostgreSQL 16 and later** may not fit CloudNativePG's declarative
  roles; step 1 settles it before step 2 builds on it.
- **Long-lived connections through the API.** A tunnel holds a server's connection for up to eight
  hours; step 5 bounds how many, and a deployment of EHOS ends them, which `ehosctl` reports.
