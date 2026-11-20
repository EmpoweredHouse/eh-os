---
status: accepted
date: 2026-10-17
decision-makers: [Emil]
consulted: [D-54, D-87, D-99, D-104, D-109, D-115, "#609", CloudNativePG 1.30's declarative role management, OpenBao's PostgreSQL database plugin, PostgreSQL 18's CREATE ROLE and DROP OWNED]
---

# D-116 · A person reaches an application's database through a session EHOS decides, with a role of their own that OpenBao makes and drops, over a tunnel through EHOS's API

*Amended by [D-191](0191-a-data-session-calls-no-routine-of-its-schema-so-a-statement-that-makes-postgresql-call-one-for-it-is-refused.md) (accepted, 20 November 2026):* "no capability calls the application's functions" also refuses a statement for which PostgreSQL calls a routine of the schema for the session: an insert through a default that calls one, an insert or an update through a check, a generated column or an index that calls one, a write that fires a trigger whose `SECURITY INVOKER` function calls another, and a read of a view or a row-level security policy that calls one. The grants stay as they are. A session's write still fires the application's triggers and rules, and a `SECURITY DEFINER` trigger function, a foreign key's action or a rule runs as the owner.

*Amended by [D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md) (accepted, 16 November 2026, not built yet):* data sessions are for the instances EHOS runs. A person reaches a database outside the installation by its provider's means, and EHOS decides and records none of it.

*Amended by [D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md) (accepted, 12 November 2026):* who makes a session's role and how it gets its privileges change. CloudNativePG makes it from the operator's object, as a member of a read or a write group role of its schema; `ehosctl` makes its password and EHOS holds only what verifies it; a keeper in `ehos-data` ends its connections; no instance that EHOS runs has a managing role, and OpenBao makes, renews and drops nothing. A database outside the installation keeps the managing role its administrator gave (D-170). In "A session", opening one asks OpenBao nothing, no response carries a password, and an end revokes no lease. D-150 and D-167, which amended this record, are superseded.

*Amended by [D-167](0167-the-operator-keeps-each-instance-s-managing-role-password-in-openbao-before-it-makes-the-role-and-writes-openbao-s-connection-again-from-it-never-changing-it.md) (accepted, 12 November 2026):* the operator keeps each instance's `ehos_sessions` password in OpenBao before it makes the role, every pass writes the role's Secret and OpenBao's connection from the password kept, and the password never changes; the recovery when OpenBao loses its connection is that the operator writes the connection again from it.

*Amended by [D-150](0150-the-operator-makes-each-instance-s-managing-role-through-cloudnativepg-once-then-lets-go-of-its-object-so-the-roles-it-makes-stay-its-own.md) (accepted, 29 October 2026):* the operator makes `ehos_sessions` through CloudNativePG's `DatabaseRole` once, marks the instance's `apps` `Database` with its `Cluster`'s uid, and deletes the object, keeping the role, since CloudNativePG revokes every membership its object does not list; the role's attributes are then held by nothing, and the recovery below when OpenBao loses its connection no longer holds: the role keeps its first password until Stage 14's step 3 decides how it is replaced.

*Amended by [D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md) (accepted, 28 October 2026, not built yet):* a person's database session reaches its instance through a data gateway of EHOS's image, not the governance plane, whose rule (D-125) stays as it is; a client proves its session with a key of its own; reading or writing a production environment's data holds only from a binding at that environment; each instance keeps connections for its applications and gives sessions a share; a deployment ends the database sessions on its application × environment first; and port sessions wait for a decision of their own (#1070).

Amends [D-54](0054-resources-bindings-and-a-schema-with-two-roles.md) (a managing role on each
instance, and what the grants Job grants and revokes), [D-55](0055-operator-realises-environments-and-deployments.md)
(the admission policy's one exception), [D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)
(`db connect` and `tunnel` exist) and [D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)
(OpenBao's `database` mount, and who may use it).

## Context and problem statement

A developer looking for the rows behind a bug in `ledger` in `staging` has no way in through EHOS.
D-54 gives each application × environment a schema, an owner role that migrates and a runtime role
that serves. The operator generates their passwords and writes them once, as Secrets that only a
workload is given ([D-56](0056-what-a-workload-is-given-at-start.md)). The governance plane never
holds them, and no interface of EHOS returns a secret's value
([D-104](0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)).
On 5432 each instance admits EHOS's environment namespaces and CloudNativePG's operator, nothing
else. So the way in that exists is the cluster's own access, outside the product: read the Secret,
`kubectl port-forward`, act as the application. Nothing EHOS keeps records it.

D-87 calls that the platform plane and says reaching an application's database or port is governed:
EHOS decides from the person's roles, issues a short-lived credential for that environment, and
records the session's start and end. Stage 14 builds it
([ROADMAP](../ROADMAP.md#stage-14--reaching-an-applications-data-through-ehos),
[plan](../plans/stage-14-reaching-an-applications-data-through-ehos.md)). Its "done when": a person
bound the capability opens a session, one without it is refused, both are recorded, and the
credential stops working when it expires.

On 17 October 2026 the user chose the shape (#609):

- each session gets a role of its own, made and dropped by OpenBao's database secrets engine;
- `ehosctl` both starts `psql` and prints a connection for another client;
- `ehosctl tunnel` reaches the ports an application serves;
- a credential lasts one hour unless asked otherwise, eight at most.

This record says how, and settles what that choice leaves open.

Four facts shape the how:

- PostgreSQL checks `VALID UNTIL` only at sign-in. A connection opened before that moment keeps
  running after it.
- Since PostgreSQL 16, a role with `CREATEROLE` gets `ADMIN OPTION` on each role it creates, and may
  grant membership only in roles it holds `ADMIN OPTION` on. CloudNativePG creates the roles it
  manages as the instance's superuser, and its `inRoles` grants plain membership.
- Any role may create a large object without a privilege, and `DROP ROLE` fails while the role owns
  anything or holds a privilege. OpenBao runs a role's revocation statements in one transaction, so
  one failing statement undoes the rest.
- CloudNativePG ignores roles that neither a `DatabaseRole` nor the `Cluster` names.

## Decision drivers

1. A person never acts as the application on its database. Its owner and runtime roles are never
   handed out, and the instance's own records show which session a statement came from.
2. EHOS decides every session from the person's role bindings at one scope, and records its
   opening, refusal and end ([D-31](0031-roles-and-the-union-credential.md), FM-16, FM-21).
3. When a session ends, for any reason, its connections end and its credential stops working.
   Expiry must hold even with EHOS stopped.
4. Reading is the default. Writing rows is granted on purpose, for one environment. Changing
   structure stays with migrations.
5. Nothing at run time needs PostgreSQL's superuser, and each object keeps one writer (D-54).
6. Standard tools do what they already do: OpenBao issues and revokes credentials, libpq verifies
   the instance, CloudNativePG keeps its roles.
7. Sessions cannot take an instance's connections or locks away from the applications on it.

## Considered options

Who makes a session's role:

1. **OpenBao's `database` secrets engine** with its PostgreSQL plugin, connected to each instance as
   a managing role.
2. **The operator, as a CloudNativePG `DatabaseRole`** with `validUntil`.
3. **The application's own roles handed to the person**: the runtime role for reading and writing.

How a session's role gets its privileges, under option 1:

1. **Granted directly when the role is made**, by a managing role that holds the schema's
   privileges with `GRANT OPTION`.
2. **Membership in a read and a write group role per schema**, which the managing role creates and
   so administers.

How the person's client reaches the instance:

1. **A tunnel through EHOS's API**: one WebSocket per connection, with TLS end to end between the
   client and the instance.
2. **The instance on the ingress**, routed by SNI with PostgreSQL 17's direct TLS negotiation.
3. **`kubectl port-forward`**, with a kubeconfig scoped to the person.

## Decision outcome

- **OpenBao's `database` secrets engine** (the user's choice), because its lease ends a session's
  connections and drops its role on time even with EHOS stopped, which `VALID UNTIL` alone cannot.
- **Privileges granted directly**, because group roles would need something to run SQL as the
  managing role before the grants Job can grant to the groups, and nothing does today but OpenBao.
- **A tunnel through EHOS's API**, because it keeps the instances off the network outside the
  cluster, and lets EHOS close a session's connections itself.

### Who may open a session

| Capability | Lets a person, within scope |
| --- | --- |
| `ehos.data.read` | Open a database session that may `SELECT` from the schema's tables and sequences |
| `ehos.data.write` | Open one that may also `INSERT`, `UPDATE` and `DELETE`, and use the sequences |
| `ehos.port.reach` | Open a tunnel to a port the application lists in `serves`, never its health port |

No capability gives DDL or calls the application's functions. A table, a column, an index or a
function changes only through the application's migrations.

| Role | Holds | Bound at |
| --- | --- | --- |
| `ehos.data_reader` (new) | `ehos.data.read` | the whole platform, one application, or one application × environment |
| `ehos.data_writer` (new) | `ehos.data.read`, `ehos.data.write` | one application × environment only |
| `ehos.port_user` (new) | `ehos.port.reach` | the whole platform, one application, or one application × environment |
| `ehos.application_administrator` | gains `ehos.data.read` and `ehos.port.reach`, as it holds `ehos.telemetry.read` ([D-102](0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md)) | as today |
| `ehos.administrator` | every capability, as today | as today |
| `ehos.platform_operator` | none of them. Running the platform reads no application's data | as today |

- `ehos.data_writer` is bound only at one application × environment, as `ehos.people_reader` is
  bound only at the whole platform. Writing in `production` is granted for `production` by name,
  except to an installation's administrator: `ehos.administrator` holds every capability wherever it
  is bound, so one bound on an application may write in each of its environments.
- D-31's rule refuses binding a role that holds a capability the binder lacks at that scope. An
  application's administrator never holds `ehos.data.write`, so they cannot bind `ehos.data_writer`.
  At first only the installation's administrator can. Anyone they bind `ehos.data_writer` and
  `ehos.role_binding.manage` together on an application × environment can bind it there too.
- A session is a person's. An agent or a deployment identity is refused even where a binding would
  allow it. Agents hold no credential yet, and a deployment identity deploys
  ([D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md));
  giving either a database is a decision of its own.

### The managing role on each instance

- **What it is.** On each managed instance, the operator writes a `DatabaseRole` `ehos_sessions`
  the first time it realises a resource binding there: `LOGIN`, `CREATEROLE`, a member of
  `pg_signal_backend`, a connection limit of 3, nothing else. The admission policy refuses
  `createrole` and memberships on every other `DatabaseRole` (D-55). It admits exactly this name with
  exactly these attributes.
- **Its password.** The operator generates it as it does an application role's, and writes it once
  to two places:
  - the Secret in `ehos-data` that the `DatabaseRole` names;
  - OpenBao's `database/config/<instance>` connection, once CloudNativePG reports the role applied.
    It retries while OpenBao refuses for a connection not yet possible.
- **That connection.** It verifies the instance against the data CA (`sslmode=verify-full`). It
  opens at most two connections and keeps one idle (`max_open_connections`,
  `max_idle_connections`), below the role's limit of 3. It sends passwords as SCRAM verifiers (`password_authentication = "scram-sha-256"`), so a failed
  statement in the instance's log shows no password.
- **When OpenBao loses the connection.** The operator may read the connection's settings, which
  hold no password, so it sees when the connection is missing, for example after OpenBao is restored
  from an older snapshot. It then generates a new password and writes both places again: it deletes
  and recreates the Secret, which it may not read, and rewrites the connection.
- **No `rotate-root`.** OpenBao's `rotate-root` is not used: CloudNativePG would set the password
  back to the Secret's value the next time the operator applies the `DatabaseRole`.
- **What the grants Job adds** for every schema. It still runs as the schema's owner:
  - grants `ehos_sessions` the runtime role's privileges `WITH GRANT OPTION`: `USAGE` on the schema;
    `SELECT`, `INSERT`, `UPDATE`, `DELETE` on its tables; `USAGE`, `SELECT` on its sequences. It
    grants them on what exists and as the owner's default privileges, as it does for the runtime
    role;
  - revokes `EXECUTE` from `PUBLIC` on the schema's routines (functions and procedures): on what
    exists, and on what the owner makes later through the owner's own default privileges, without
    `IN SCHEMA`, since a schema's default privileges cannot take away PostgreSQL's built-in grant
    to `PUBLIC`. It grants `EXECUTE` on them to the runtime role, on what exists and by default
    privileges. So a session cannot call a routine the migrations made, `SECURITY DEFINER` ones
    included, which run as the owner.
- **`pg_hba` needs no change.** `hostssl apps all all scram-sha-256` admits the managing role and
  every session role to `apps`, over TLS.

### A session's role

For each resource binding the operator writes two OpenBao roles,
`database/roles/<schema>_read` and `database/roles/<schema>_write`. Their statements are generated
by the operator's code, with the schema's name as the binding derives it (D-63), quoted. OpenBao
keeps them and runs them as `ehos_sessions`:

- **Making it.**
  - `CREATE ROLE` with `LOGIN`, the password OpenBao generated, `VALID UNTIL` the lease's end and a
    connection limit of 3.
  - Then `GRANT` the new role to `ehos_sessions` `WITH INHERIT TRUE, SET FALSE`, which its
    `ADMIN OPTION` allows and which lets it drop what the role owns later.
  - `ALTER ROLE … SET` its `search_path` to the schema, `statement_timeout` to 5 minutes,
    `lock_timeout` to 5 seconds and `idle_in_transaction_session_timeout` to 1 minute.
  - Privileges: `USAGE` on the schema and `SELECT` on its tables and sequences. For `_write`, also
    `INSERT`, `UPDATE`, `DELETE` on its tables and `USAGE` on its sequences.
  - A table created during the session is not granted to it; a new session sees it.
- **Renewing it.** `ALTER ROLE … VALID UNTIL` the lease's new end.
- **Ending it.**
  - `ALTER ROLE … NOLOGIN`, so it cannot connect again.
  - `pg_terminate_backend` with a wait, for each of its connections.
  - `DROP OWNED BY` the role, which removes what it made (a large object) and every privilege
    granted to it.
  - Then `DROP ROLE`.
  - None of these names the schema, so they still work after a teardown has dropped it.
- **Its name.** `ehos_s_` and a random suffix from OpenBao's username template, within PostgreSQL's
  63 characters. The session's record in EHOS names it, so a line in the instance's log leads to a
  person.
- **Its lifetime.**
  - Each OpenBao role's `default_ttl` is one hour. Its `max_ttl` is the installation's ceiling:
    eight hours, unless the chart's values set it lower (`dataAccess.maxSessionTtl`).
  - A person may ask for a different lifetime up to the ceiling. For a longer one, the governance
    plane renews the lease right away with the requested lifetime as its increment, which OpenBao
    counts from now and caps at `max_ttl`, and which moves `VALID UNTIL`. A shorter one, the
    governance plane ends at its time; with EHOS stopped it lasts its default hour.
  - A session is not extended once opened; the person opens another.

OpenBao revokes a lease by itself when it expires, so a session ends on time with the governance
plane stopped.

### What OpenBao lets each part do

| Part | Gains |
| --- | --- |
| The governance plane (`ehos-governance`) | `read` on `database/creds/*`, which issues a credential; `update` on `sys/leases/renew` and `sys/leases/revoke`, which lengthen and end one, revoking with `sync` so a failed revocation is reported. Still no `read` under `ehos/data/*` |
| The operator (`ehos-operator`) | `create`, `read`, `update`, `delete`, `list` on `database/config/*` and `database/roles/*`; `update` with `sudo` on `sys/leases/revoke-prefix/database/creds/*`, called with one role's name |

The two lease paths are not narrowed: OpenBao takes the lease's ID from the request's body over
its path, so a path in a policy does not limit which lease is renewed or revoked. The governance
plane can act on any lease whose ID it knows; it is told only those of the credentials it asked
for, and a lease's ID is random.

A new installation mounts `database` from OpenBao's `initialize` stanzas, with the policies above.
On an installation made before this version, EHOS cannot change OpenBao's policies itself, because
self-initialisation runs once (D-99). There the installation administrator runs a step of the
upgrade through `ehos-admin` with the cluster's own access, as `docs/INSTALLING.md` will say.

### A session

- **Opening it.** A person sends
  `POST /api/v1/applications/<app>/environments/<env>/sessions` with:
  - the kind, `database` or `port`;
  - for a database, the level, `read` or `write`; for a port, the name of the entry in `serves`;
  - optionally a lifetime.

  EHOS checks, in order:
  - the principal is a person;
  - the capability at the application × environment;
  - that the person has no other open database session there;
  - that the instance has fewer open sessions than the installation allows
    (`dataAccess.maxSessionsPerInstance`, 8 by default).

  A refusal is recorded, and EHOS asks OpenBao nothing. If the session is allowed, EHOS:
  - asks OpenBao for a credential on the schema's `_read` or `_write` role;
  - renews the lease if the person asked for longer;
  - keeps the session: person, application, environment, kind, level or port, the role's name, the
    lease, when it opened, when it expires;
  - records it.

  Only this response ever carries the password.
- **What the response holds.**
  - For a database: the role's name and password; the instance's service name, port and database;
    the data CA's certificate, which is public; when it expires.
  - For a port: the entry's name, its port, when it expires.
- **The tunnel.** `GET /api/v1/sessions/<id>/tunnel`, upgraded to a WebSocket.
  - It is authenticated with the person's current credential from `ehosctl login`, in the
    `Authorization` header and never in the URL, so no access log holds it.
  - Binary frames carry the bytes of one TCP connection. A client that opens several connections
    opens several WebSockets: for a database up to the role's connection limit, for a port up to 3.
  - The governance plane's server pipes them to the instance's read-write service on 5432, or to
    the application's service on the entry's port. The target comes from the session, never from
    the request.
  - Only the session's own person may open its tunnel.
- **TLS end to end, against an honest governance plane.**
  - `ehosctl` gives libpq `host` as the instance's service name, `hostaddr` as `127.0.0.1`, the
    local port, `sslmode=verify-full` and the CA, so the client verifies the instance's certificate
    itself. A governance plane working as built carries ciphertext and logs no query.
  - The CA comes in the governance plane's own response, so a compromised one could give its own
    and read the session. That is within what
    [D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)
    already concedes.
  - A port's tunnel carries what the application speaks on that port, often plain HTTP inside the
    cluster, and the governance plane can read it. The WebSocket itself runs over EHOS's TLS.
- **Ending it.** A session ends when:
  - its client exits (`db connect`);
  - it expires;
  - someone who may ends it from the console, the API or `ehosctl`;
  - a check every fifteen seconds finds the person no longer holds the capability or is disabled,
    as [D-97](0097-the-api-follows-logs-as-server-sent-events-each-tail-checked-again-every-fifteen-seconds-and-ended-after-an-hour.md)'s
    tail does.

  The check reads the session's row too, so a session ended through one replica closes its tunnels
  on another within fifteen seconds. Each end revokes the lease, closes the tunnels and records the
  end with its reason; a revocation OpenBao reports failed is recorded as such.

  Who may end a session: its own person, or anyone holding `ehos.role_binding.manage` at a scope
  that includes it. So an application's administrator can end a write session on their
  application's production.
- **Recorded.** Audit actions `data.session.open` (allowed or refused) and `data.session.end`, each
  with the person, the application × environment, the kind, the level or port, the role's name and
  the expiry. Never the password, and never anything the session sends.

### The network

- The data instances admit, on 5432, the governance plane's server and OpenBao, beside the
  environment namespaces and CloudNativePG's operator.
- An environment's namespace admits the governance plane's server on each port an application lists
  in `serves`, to that application's pods only. The operator writes that rule with the
  environment's others.
- OpenBao gets egress to `ehos-data` on 5432, and the data CA mounted.

### `ehosctl`

- `ehosctl db connect <app> --env <env> [--write] [--ttl <duration>]`:
  - opens a session and listens on a local port;
  - starts `psql` with the connection in libpq's variables and the password in a temporary
    password file only the person can read, not in the process's environment;
  - ends the session when `psql` exits or the tunnel closes.

  `ehosctl doctor` checks that `psql` is installed.
- `ehosctl db tunnel <app> --env <env> [--write] [--ttl <duration>]` opens the same session, keeps
  the tunnel until interrupted, and prints the connection, password included, for another client.
- `ehosctl tunnel <app> --env <env> --serve <name> [--local <port>]` opens a port session.
- Each route's row goes into `docs/ehosctl.md` with the route, which the router's test holds.

### Consequences

- Good, because nobody acts as the application on its database. The instance's log names a
  session's role, the audit record names its person, and neither the owner's nor the runtime role's
  password leaves the namespace.
- Good, because OpenBao ends a session at its lease's end, closing its connections and dropping its
  role, with EHOS running or not. EHOS also closes the tunnel. `VALID UNTIL` refuses a new sign-in
  after the end, though it closes no open connection.
- Good, because writing rows is granted per application × environment, by someone who holds that
  right there; no session changes a table's structure or runs the application's functions.
- Good, because each object keeps one writer:
  - the operator writes the managing role and OpenBao's configuration;
  - OpenBao writes the session roles, which CloudNativePG ignores.
- Bad, because the governance plane, the part facing the world, can now reach every data instance's
  port, mint a credential on any schema, and read a session it hands a false CA.
  [D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)
  already says a compromised governance plane reaches every application, and that neither EHOS's
  record nor OpenBao's audit can be relied on to show what it did. This gives it a shorter way, not
  a new reach. Nothing mitigates it.
- Bad, because `ehos_sessions` can read and write every schema on its instance, with grant option,
  create roles, and end any connection but a superuser's.
  - Whoever can write OpenBao's `database/roles` can have it run any statement within that: the
    operator, `ehos-admin`, or a compromised OpenBao. So can whoever holds its password, which the
    Secret in `ehos-data` and OpenBao both hold.
  - Such a principal could leave a role with no expiry that CloudNativePG never sees. Whoever holds
    the cluster could already do that.
  - OpenBao is now a component whose compromise reaches every application's data. Nothing in this
    record finds such a role; a later step may list the instance's roles against open sessions.
- Bad, because the credential passes through the governance plane once, in a response. It is not a
  secret's value in D-104's sense, which stays unreadable, but an interface returns it. Mitigation:
  it is the person's own, for one session, an hour by default.
- Bad, because a session can still hold what its person chooses to.
  - It can override its timeouts with `SET`, keep a transaction open, and block a migration, with
    every application query behind it, until its lifetime ends.
  - A read session can write large objects into the instance's storage until it ends.
  - Mitigation: the defaults above, one open session per person and application × environment, a
    limit per instance, and ending a session from the console or `ehosctl`.
- Bad, because sessions take connections from an instance's `max_connections`: up to 3 for each
  session role, and 3 for `ehos_sessions`. With the default limit of 8 sessions that is 27, beside
  what each application role may take, and nothing adds them up yet
  ([#536](https://github.com/EmpoweredHouse/eh-os/issues/536)).
- Bad, because a tunnel holds a connection on one of the governance plane's servers for up to eight
  hours. A deployment of EHOS ends every open tunnel; `ehosctl` says so, and the person reopens the
  session. The step that builds the tunnel bounds how many one server holds.
- Bad, because a port session reaches whatever the application serves inside the cluster, which can
  include endpoints never meant for people. Driver 1 is about the database. An application's
  administrator can bind `ehos.port_user`, and could already deploy any image there.
- Bad, because a session sees only the tables that existed when it opened.
- Bad, because restoring OpenBao from a snapshot older than a session loses that session's lease.
  Its role is then never dropped by OpenBao, its open connections outlive its end, and EHOS's own
  revocation fails on a lease OpenBao no longer knows; only `VALID UNTIL` still refuses a new
  sign-in. EHOS's record names the role, so the installation administrator can drop it; a later
  step may compare the instance's `ehos_s_` roles with the open sessions.
- Bad, because an installation made before this version needs its installation administrator to run
  an upgrade step with the cluster's own access before sessions work.
- Neutral: OpenBao's database engine is one more of its parts EHOS relies on. Its revocation quoted
  schema names wrongly before 2.5.3 (CVE-2026-39946); the chart runs 2.7.1. EHOS's schema names are
  restricted to `[a-z0-9_]` (D-63), and the statements that end a session name no schema.

### Confirmation

- FM-16 and FM-21: through the console, the API and `ehosctl` alike (P-4), a session refused at
  each scope is recorded and asks OpenBao nothing, and so is one asked for by an agent.
- FM-20: removing a person's role binding while their session is open ends it within fifteen
  seconds, its connections with it.
- P-3:
  - a session's role can neither use another application's schema nor create a table in its own;
  - a read session cannot insert;
  - neither can call a function the migrations made.
- On the cluster:
  - a credential works, then stops working after its lease is revoked or expires, and its open
    connection is gone;
  - the same holds for a session whose role made a large object;
  - a resource binding torn down revokes its sessions and removes its OpenBao roles, and no other
    binding's.
- No password in EHOS's database, logs or audit record, or in the instance's log after a failed
  statement, checked the way D-99's values are.
- The admission policy admits `ehos_sessions` with exactly its attributes, and refuses `createrole`
  on any other `DatabaseRole`.
- Stage 14's closing test runs all of the above with the released `ehosctl`.

## Pros and cons of the options

### OpenBao's database secrets engine

- Good, because a lease ends the role and its connections on time, with EHOS stopped.
- Good, because issuing, renewing and revoking credentials is what it is built for.
- Bad, because it needs a managing role on every instance with `CREATEROLE`.
- Bad, because its revocation statements run in one transaction, so they must be ones that cannot
  fail on what a session made.

### The operator writing a `DatabaseRole` with `validUntil`

- Good, because CloudNativePG would keep every role, one writer for all of them.
- Bad, because `validUntil` leaves open connections running.
- Bad, because the password would sit in a Secret in `ehos-data` that nothing in EHOS may read, so
  it could not reach the person without a new reader.
- Bad, because each session would be a cluster object the operator creates and deletes.

### The application's own roles

- Good, because nothing new is made.
- Bad, because a person would act as the application, with a password that never expires and that
  every pod of the application also holds. Drivers 1 and 3 fail.

### Privileges granted directly

- Good, because only OpenBao and the grants Job run SQL for sessions, and both already exist.
- Bad, because `ehos_sessions` holds every schema's privileges with grant option, and a session
  sees only the tables that existed when it opened.

### Privileges through group roles

- Good, because a session would see tables created after it opened, and `ehos_sessions` would hold
  no schema's privileges itself.
- Bad, because only a role `ehos_sessions` creates is one it administers, so something must
  connect as `ehos_sessions` to create each schema's groups, before the grants Job grants to them.
  OpenBao runs SQL only when it issues or ends a credential. A Job with that password would be one
  more holder of it, and one more ordering between the operator, CloudNativePG and the grants Job.

### The instance on the ingress

- Good, because a client would connect directly, with no tunnel to hold.
- Bad, because every instance would face the network outside the cluster, guarded by a password
  alone.
- Bad, because EHOS could not close a session's connections itself.

### `kubectl port-forward`

- Good, because it exists.
- Bad, because a person would need the cluster's own access, which D-87 keeps out of the governed
  plane. What they could do would follow the cluster's permissions, not EHOS's roles, and nothing
  would record the session in EHOS.

## More information

Decided under #609. The user chose the shape on 17 October 2026; this record settles the rest.

- Stage 14's plan: [stage-14-reaching-an-applications-data-through-ehos.md](../plans/stage-14-reaching-an-applications-data-through-ehos.md).
- CloudNativePG 1.30, [declarative role management](https://cloudnative-pg.io/docs/1.30/declarative_role_management):
  `inRoles` gives membership; roles it does not name are ignored.
- OpenBao, [PostgreSQL database plugin](https://openbao.org/docs/api/secret/databases/postgresql/).

Not in this record:

- recording what a session ran (pgaudit, or a protocol-aware proxy);
- a break-glass path for the cluster's own access (D-87);
- databases EHOS does not manage, whose managing role is their owner's to give;
- asking for approval or a reason before a session.

Revisit if:

- a session must outlive a deployment of EHOS;
- something other than OpenBao must run SQL as `ehos_sessions` anyway, which would make group roles
  cheap;
- a client's installation asks that writing in production need a second person.
