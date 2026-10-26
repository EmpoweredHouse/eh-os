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
| 1b · The tunnel's network against D-125 | ◐ [D-144](../adr/0144-the-governance-plane-reaches-the-data-instances-and-the-environments-workloads-for-a-session-s-tunnel-and-each-workload-admits-it-only-to-the-ports-it-serves.md) accepted by the user on 23 October 2026; merging in PR #964 | [#962](https://github.com/EmpoweredHouse/eh-os/issues/962); PR #964 |
| 2 · A managing role on every instance | ☐ | |
| 3 · OpenBao issues a person's database credential | ☐ | |
| 4 · A session: decided, recorded, ended | ☐ | |
| 5 · The tunnel through EHOS | ☐ | |
| 6 · `ehosctl db connect`, `db tunnel` and `tunnel` (ehos-tools) | ☐ | |
| 7 · The console's sessions | ☐ | |
| 8 · The closing test | ☐ | |
| 9 · Close the stage | ☐ | |

**Current:** the stage started on 23 October 2026, Stage 8 and Stage 16 being closed. Its plan was
read that day against what changed after D-116 (D-117 to D-139, and the code since): the shape
holds, and one thing collided. D-125, accepted after D-116, lets the governance plane connect only to
what its rule names, which leaves out the data instances and the applications' pods the tunnel
reaches. Step 1b (#962) settled it in D-144, accepted by the user on 23 October 2026, who chose
the variant that has the governance plane reach the workloads on any port and each workload
admit it only to the ports it serves. What the reading found for the other steps is written into them below. No step has code yet.

**Next:**

1. Step 2: the managing role `ehos_sessions` on every instance, the admission policy's exception,
   and the grants Job's new grants and `EXECUTE` revoke; its issue opened when it starts.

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
  over TLS. The governance plane cannot reach it today; D-144 has it reach every instance on 5432
  for a session's tunnel, from step 5.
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
   capability of its own and recorded the same way.
5. **A credential lives one hour unless asked otherwise, eight at most**; the installation may set
   a lower ceiling.

What follows from those (who may open a session, the managing role on each instance, a session's
role and how it ends, OpenBao's policies, the tunnel, the network, the limits) is settled in
[D-116](../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md),
accepted on 17 October 2026. The steps below follow it; where they differ, the record wins.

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
- It also settles what the user did not choose: how a session's role gets and loses its
  privileges without a superuser, who writes OpenBao's database configuration and roles, where the
  managing role's password is kept, the limits on sessions and connections, and what a compromised
  governance plane, operator or OpenBao gains.
- Depends on nothing. Ends with the record accepted by the user, and `docs/architecture/` updated
  in the same pull request (the `ehos-dev:architecture` skill): a new crossing, the governance plane
  to the data instances.

### 1b · The tunnel's network against D-125

- D-144, amending D-116 and D-125: the governance plane's rule also reaches the data instances on
  5432 and the environments' workload pods on any port; the instances admit it on 5432; each
  workload admits it only to the ports of its `serves`, beside the ingress controller's rule.
- The architecture's pages say where the governance plane will connect once step 5 builds it.
- Depends on step 1. Ends with D-144 accepted by the user and merged.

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
- Tests: the Job's statements and the admission policy (unit); on the cluster, `ehos_sessions` can
  make a role, grant it `SELECT` on a schema, end its connection and drop it after it made a large
  object; a role it makes cannot create a table or call a function a later migration made; the
  application still calls its own.
- Depends on step 1. Ends with every binding, old and new, granting `ehos_sessions`.

### 3 · OpenBao issues a person's database credential

- OpenBao's `database` mount: one connection per managed instance, written by the operator with
  `ehos_sessions`'s password, and two roles per binding, `<schema>_read` and `<schema>_write`, with
  D-116's statements; default lifetime one hour, eight at most, the installation's ceiling in
  `dataAccess.maxSessionTtl`.
- The policies D-116 lists, in `initialize` for a new installation and as an upgrade step through
  `ehos-admin` for an existing one, written in `docs/INSTALLING.md`.
- OpenBao's egress to `ehos-data` on 5432, the instances admitting it, and the data CA mounted.
  One rule of the chart's selects every instance, as `ehos-data-from-environments` does; #523's
  rules per instance are for an instance's own pods.
- A binding's removal (#652) holds until its leases are revoked and its two OpenBao roles removed,
  as it holds for its grants Job; an expiring ephemeral environment (D-133) goes the same way.
- Tests: the chart's (the policies, the network rules); on the cluster, a credential works, works no
  more after its lease is revoked, and its open connection is gone; a torn-down binding's leases are
  revoked and its OpenBao roles removed.
- Depends on step 2. Ends with the Cluster job passing.

### 4 · A session: decided, recorded, ended

- `Ehos.DataAccess` (name decided on the issue): opening a session checks, in D-116's order, that
  the principal is a person, the capability for the application × environment, one open database
  session per person there and the instance's limit; asks OpenBao for the credential and renews it
  for a longer lifetime; keeps the session (person, application, environment, kind, level or port,
  role's name, lease, opened, expires, ended and why) and records it; ending it revokes the lease.
  One function behind the console, `/api/v1` and `ehosctl`.
- The capabilities in `Ehos.Authority`'s catalogue and the roles the record names, with
  `ehos.data.write` holding only at one application × environment; audit actions
  `data.session.open` and `data.session.end`; ending a session for its person or whoever holds
  `ehos.role_binding.manage` there. Each new capability implies `ehos.console.use`, as every EHOS
  capability does (D-131).
- Opening a session waits for a role binding being removed and reads the person again under that
  lock, as issuing a credential does (#553).
- `/api/v1` routes to open, list and end sessions, and their rows in `docs/ehosctl.md`, which the
  router's test holds.
- Tests: granted and refused at each scope, and refused for an agent; the limits; a refused request
  asks OpenBao nothing; an ended
  session's lease is revoked; nothing returned or logged carries the password but the one response
  that opens the session.
- Depends on step 3.

### 5 · The tunnel through EHOS

- A WebSocket endpoint on the governance plane's server that pipes one TCP connection per
  WebSocket between an open session and its target, the instance's read-write service or an entry
  of the application's `serves`; as many WebSockets per session as D-116 allows, and a bound on how
  many a server holds.
- Checked again every fifteen seconds against the session's row and the person's role bindings,
  which also closes on one replica a session ended through another; closed at expiry; each close
  ends the session with its reason.
- The network rules, as D-144 has them: the governance plane's rule reaches the data instances on
  5432 and the environments' workload pods on any port (the chart); the instances admit it on 5432
  (the chart, one rule for every instance); each workload admits it only to the ports of its `serves` (the
  operator, beside the ingress controller's rule).
- Tests: bytes pass both ways; the tunnel closes at expiry and on revocation; a session cannot be
  used by another person; the health port and a port the application does not serve are refused;
  the credential is never in a URL.
- Depends on step 4.

### 6 · `ehosctl db connect`, `db tunnel` and `tunnel` (ehos-tools)

- `ehosctl db connect <app> --env E [--write] [--ttl D]`: opens a session, listens on a local port,
  starts `psql` with the connection as libpq variables and the password in a temporary password file
  only the person can read, and ends the session when `psql` exits or the tunnel closes.
- `ehosctl db tunnel <app> --env E [--write] [--ttl D]`: the same tunnel, kept open until
  interrupted, printing the connection (host, port, `hostaddr`, user, password, the CA's path, when
  it expires) for another client.
- `ehosctl tunnel <app> --env E --serve <name> [--local L]`: a port the application serves.
- The person's credential travels in the WebSocket's `Authorization` header, never in its URL.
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
   sign-in is refused, also for a session whose role made a large object;
5. a session ended from the console closes its tunnel;
6. `ehosctl tunnel` reaches a port the application serves and is refused its health port;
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

- **A new crossing.** The governance plane, the most exposed component, reaches the data instances'
  port for the first time, and passes a credential once. The record states what it adds to D-115's
  threat model; step 5's tests hold that a session serves only its person and its target.
- **A privileged role on every instance.** The managing role can read and write every schema on its
  instance, create roles and end connections. Its password is in a Secret in `ehos-data` and in
  OpenBao, and whoever can write OpenBao's database roles can have it run any statement within that
  (D-116's consequences).
- **Connections an instance has to give.** Sessions take up to 27 connections from an instance
  beside its applications' (D-116), and nothing sums them against `max_connections`, which each
  instance may now set (#524): [#536](https://github.com/EmpoweredHouse/eh-os/issues/536), open.
- **A session holds what its person chooses to.** Its timeouts can be overridden, so an open
  transaction can block a migration until the session ends; step 4's limits and ending a session
  from the console bound it.
- **Long-lived connections through the API.** A tunnel holds a server's connection for up to eight
  hours; step 5 bounds how many, and a deployment of EHOS ends them, which `ehosctl` reports.
