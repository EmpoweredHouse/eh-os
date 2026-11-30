---
status: accepted
date: 2026-10-28
decision-makers: [Emil]
consulted: ["#962", "#964", "#536", "#553", "#570", "#574", "#778", D-26, D-31, D-55, D-102, D-115, D-116, D-117, D-125, "PostgreSQL 18's reserved_connections, pg_use_reserved_connections and log_connections, and libpq's channel_binding and require_auth", "pgjdbc 42.7.12 (CVE-2026-54291)", "HashiCorp Boundary", "Teleport's database access"]
---

# D-149 · A person's database session reaches its instance through a data gateway of its own, not the governance plane

*Amended by [D-214](0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md) (accepted, 30 November 2026, not built yet):* the internal listener also admits the `mcp` role's service account, each account to its own routes only, with a pool of its own for the role.

*Amended by [D-203](0203-a-binding-that-reaches-a-production-environment-s-data-ends-on-its-own-and-is-given-for-a-reason-and-a-second-person-s-approval-waits-for-an-installation-that-asks-for-it.md) (accepted, 26 November 2026):* in a production environment, `ehos.data.read` and `ehos.data.write` hold only from a role binding of `ehos.data_reader` or `ehos.data_writer` there, which has an end and a reason, and a session never outlives the latest end, at its opening, of the role bindings it holds from; a second person's approval is an installation option, off and not built.

*Amended by [D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md) (accepted, 16 November 2026, not built yet):* a resource outside the installation gets no data gateway and no keeper. The connections kept for the applications, the rule that production's data is reached only from a role binding there, and the end of every session before a deployment hold on the instances EHOS runs alone.

*Amended by [D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md) (accepted, 12 November 2026):* what ends a session's connections on its instance is the keeper, whose role holds the reserved connections `ehos_sessions` held, not OpenBao; and the governance plane hands no password to the client, which makes its own.

*Amended by [D-194](0194-a-data-session-s-role-signs-in-only-from-a-relay-in-ehos-data-that-carries-the-data-gateway-s-connections-and-holds-nothing.md) (accepted, 23 November 2026):* the gateway reaches each instance through a data relay in the instances' namespace, and an instance admits a session's role from the relay's pods alone.

Amends [D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)
(where the tunnel runs, how a client proves its session, who may reach a production environment,
what keeps sessions from taking an instance or holding back a deployment, and that port sessions
wait), [D-26](0026-one-image-two-roles.md) (one more role of EHOS's image),
[D-31](0031-roles-and-the-union-credential.md) (a binding wider than a production environment does
not grant two capabilities in it) and
[D-55](0055-operator-realises-environments-and-deployments.md) (one more membership the admission
policy admits). Leaves
[D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)
as it is.

## Context and problem statement

D-116, accepted on 17 October 2026, lets a person open a session on an application's database. EHOS
decides it from their roles, OpenBao makes and drops a PostgreSQL role of their own, and the client
reaches the instance through a WebSocket tunnel that the governance plane's server pipes there.
D-116 also lets a person reach a port an application serves the same way.

D-125, accepted two days later, lets the governance plane connect only to what its network rule
names, and not to another namespace's pods. Read against it on 23 October 2026, D-116's tunnel could
not be built. D-144, accepted the same day under #962, widened the governance plane's rule to every
instance's 5432 and every application's served ports; #964, which carried it, was never merged.

Read again on 28 October 2026, that answer costs more than it seemed:

- **A flaw short of a takeover reaches the data.** D-125 exists so that code made to connect where
  it should not reaches nothing beyond the governance plane's list. With D-144 such a flaw reaches
  every instance's PostgreSQL port and every application's internal ports, silently. D-115's
  concession is about a governance plane taken over, not about this.
- **Long-lived connections on the console's server.** A tunnel holds a connection there for up to
  eight hours, every byte of a large result passes through it, and every deployment of EHOS ends
  every session.
- **A bearer secret.** Any design that opens the tunnel with something copyable lets a person hand a
  session to whoever they like, an agent among them, which D-116 refuses.

The first answer to that, D-149 as first written, also took on port sessions and an inventory of
the instances' roles, and grew past what one stage should carry. On 28 October the user cut it down
to database sessions; those two wait for decisions of their own (below).

D-116 also left two of its own consequences for later that this record takes up: a session holding
back a migration, and sessions taking an instance's connections from its applications.

## Decision drivers

1. A flaw in the governance plane short of taking it over reaches no application's data: D-125 holds
   unchanged. What a part taken over, the governance plane or the gateway, reaches is under
   Consequences.
2. The part that carries a session's bytes holds no credential that opens the data, no key that
   issues one, and no access to OpenBao.
3. A session is used only by the client that opened it: no identifier or public key it hands out
   opens it elsewhere.
4. Sessions never hold back a deployment, and do not take the connections an instance keeps for its
   applications.
5. Reading or writing a production environment's data, its people's personal data among it, is
   granted for that environment by name.
6. For the person, one command, and any PostgreSQL client they prefer that enforces channel
   binding; an open session outlives a
   deployment of the console. For the console and the API, no long-lived connection and no load a
   stranger can cause.
7. Standard tools do what they already do (D-116's driver 6), and the new part is small enough to
   read whole.

## Considered options

Where the tunnel runs:

1. **In the governance plane, its network rule widened** (D-144).
2. **A data gateway: a role of EHOS's image** that carries sessions and holds nothing else.
3. **The instance on the ingress**, reached directly with a client certificate the session issues
   (D-116's option 2, with a certificate in place of the password).
4. **An access proxy from outside**: HashiCorp Boundary, or Teleport's database access.

How a client proves its session to the tunnel:

1. **The person's API credential** (D-116).
2. **A ticket**: a random secret returned when the session opens.
3. **A key of the client's own**: `ehosctl` makes a key pair per session and proves it in TLS.

## Decision outcome

- **A data gateway**, because it keeps D-125 whole, keeps every instance off the network outside the
  cluster, and moves every long-lived connection off the console's server, while holding nothing
  that opens the data.
- **A key of the client's own**, because nothing it hands out is a secret: a copied session
  identifier opens nothing, and the gateway never sees the person's API credential.
- **Port sessions wait.** D-116's `ehosctl tunnel` and `ehos.port.reach` are not built with database
  sessions. Reaching a port needs the application to say which of its ports people may reach, a new
  version of `ehos.yaml`, rules the operator writes in each environment and admission holding them;
  that is a decision of its own,
  [#1070](https://github.com/EmpoweredHouse/eh-os/issues/1070).

### Who may reach a production environment

- **`ehos.data.read` and `ehos.data.write` in a production environment hold only from a binding at
  that application × that environment.** A binding of `ehos.data_reader` at the whole platform or at
  an application still holds in every environment within it that is not production, and in no
  production one. The same holds for every role that holds them, `ehos.application_administrator`
  and `ehos.administrator` included (D-116 let an administrator bound on an application write in
  each of its environments). This is an exception to D-31's rule that a binding holds at every scope
  inside its own, for these two capabilities in production alone.
- **Who may bind them there.** D-31's check that a binder holds what they bind counts the binder's
  roles at a wider scope, before this exception, and so does what the bindings page offers: an
  installation's administrator may bind `ehos.data_reader` and `ehos.data_writer` at a production
  environment, and an application's administrator `ehos.data_reader` there but not
  `ehos.data_writer`, themselves included. So reaching production's data is self-service for those
  who administer it, and what it adds is a binding of its own, recorded and visible on the bindings
  page until it is removed, not a second person's consent. Asking for one, or a binding that
  expires, is a later decision,
  [#1072](https://github.com/EmpoweredHouse/eh-os/issues/1072).
- **What it does not cover.** An application's logs, which `ehos.telemetry.read` reads without a
  binding by name (D-102), carry personal data too; that is left to #570 and #574.

### The gateway

- **What it is.** EHOS's image started with `EHOS_ROLE=gateway`, a Deployment in `ehos-system`.
  Its service account is bound to no role, and its only token is projected for the governance
  plane's audience.
- **What it holds.** No database connection, no OpenBao access, no signing key, no Kubernetes API
  access. It learns each tunnel's target from the governance plane.
- **Who reaches it.** The ingress controller alone, on the gateway's TLS port, in a rule of the
  chart's; the ingress controller's own rule gains that port. Its address is its own, passed through
  by name on the HTTPS entry point only, as the console's is
  ([D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)),
  with the PROXY header the gateway believes only from the ingress controller (as #778 does for the
  console). The gateway terminates TLS with its own certificate. It serves one endpoint, which opens
  a tunnel, and its health port.
- **What it reaches**, in a rule of the chart's: the cluster's DNS, the governance plane's internal
  listener, and the data instances in `ehos-data` on 5432. Nothing else.
- **The governance plane's egress rule** (D-125) is unchanged. A rule of the chart's for
  connections in admits the gateway's pods, named by their namespace and their labels, to the
  governance plane's internal listener, and nothing else to it, beside the chart's `<release>-governance-ingress` rule
  that admits the ingress controller to the console's listeners where the console is served, which
  it leaves as it is. Where the governance plane has no rule for connections in today, the chart's
  new one keeps its other ports reachable as they are.

### The internal listener

- A listener of its own on the governance plane, over TLS with a certificate from a CA the chart
  names, which the gateway verifies. It serves the gateway's two calls, resolving a session and
  checking it, and nothing of the console or the API.
- It accepts the gateway by its projected service-account token, verified against the cluster with
  its audience and the gateway's account by name (`TokenReview` or the issuer's keys, chosen on the
  step's issue, the result cached a few minutes at most).
- It runs on a pool and a concurrency limit of its own, so the gateway's calls cannot take the
  console's database connections.

### A session's key

- **Opening a session** is as D-116 says, through the governance plane, with the person's API
  credential. `ehosctl` makes a key pair for the session and sends its public half. The response
  carries the session's identifier, which is not a secret.
- **The client opens a tunnel** at the gateway's address over `wss` only, verifying the gateway's
  certificate against the CA it trusts for the console: one WebSocket per TCP connection, as D-116
  says, presenting a TLS client certificate for the session's key, self-signed, and the session's
  identifier. The private key stays in `ehosctl`'s memory and is never written to disk.
- **The gateway asks the governance plane** for the session's instance and when it expires, sending
  the fingerprint of the client certificate's key. The governance plane answers only when that key is
  the session's, and refuses otherwise without reserving anything; so a client that knows a session's
  identifier but not its key cannot take the session's slots. The gateway connects only to that instance's
  read-write service on 5432. The target comes from the session, never from the request.
- **Every fifteen seconds** the gateway asks again. The governance plane runs D-116's check: the
  session's row, the person's role bindings, the person not disabled. The gateway closes the
  session's tunnels when the answer is no and when the session expires, and reports each close, with
  its reason, until the governance plane acknowledges it.
- **While the governance plane does not answer**, as during its own deployment, the gateway refuses
  new tunnels and keeps open ones to their known expiry: a revocation the governance plane decided
  reaches OpenBao, which ends the session's connections and role on its own.
- **Before calling the governance plane** the gateway refuses a request with no client certificate
  or a malformed identifier, and bounds requests per source address and in all.
- **The governance plane counts** a session's open WebSockets: resolving one with the session's key
  reserves a slot in the session's row under a lock, atomically, and refuses past D-116's limit; an
  upgrade that then fails, and a close, release it. Each gateway replica reports its open WebSockets
  with its checks, which replace what it reported before, and a replica's slots not reported for
  thirty seconds lapse, so a replica that dies does not hold them. A replica cut off from the
  governance plane keeps its tunnels while its slots lapse, so for a moment after the governance
  plane returns a session may have more tunnels than its limit, until that replica reports; the
  session role's own connection limit of 3 still refuses a sign-in past it.
- **The gateway logs** each tunnel's open and close: session, source address, bytes each way.

### What a database client must check

- **`ehosctl` keeps the data CA's certificate, pinned by its public key,** from the first time it
  logs in to an installation on a machine, beyond logging out and in again, and uses it for every
  session; a session's response that names another is refused. cert-manager renewing the certificate changes nothing, since the
  data CA's Certificate keeps its key (`rotationPolicy: Never`). The key changes only when the
  installation administrator rotates it, with the old and new CAs trusted side by side while the
  instances are signed again; the administrator reads the new key's fingerprint from the cluster,
  never from the console, and gives it to people by a way the governance plane does not carry, and
  `ehosctl` takes the new key only when the person types it. What this does not hold:
  - a first login on a machine after the governance plane was taken over trusts what it is given;
  - the response still names the instance, so a governance plane taken over can point a session at
    another instance the data CA signed; the pin holds only while nothing the governance plane steers
    can obtain a certificate from the data CA, which is cert-manager's in `ehos-data`, where the
    governance plane writes nothing;
  - the governance plane hands the session's password to the client and names its key to the
    gateway, so it can open the person's session itself; a line in the instance's log names a
    session's role, not proof that its person acted (D-115).
- **What holds the gateway out.** The gateway holds no certificate from the data CA, which signs only
  the instances' server certificates in `ehos-data`, so a client that verifies the instance against
  the kept CA refuses the gateway posing as one. Channel binding is the second check: it ties the
  client's SCRAM proof to the TLS it actually has, so even a gateway that also obtained one instance's
  key, and so could pass a check that trusts every instance's certificate, gets no proof another
  instance accepts and no password. Neither check holds against a gateway with the key of the very
  instance a session goes to: it can end the client's TLS as that instance and open its own to it,
  with the same certificate on both sides, so it reads every session to that instance, whatever the
  client. The instances' keys stay in `ehos-data`, where the gateway has no access.
- **`ehosctl db connect`** gives `psql` the instance's name as `host`, the local address as
  `hostaddr`, `sslmode=verify-full`, the kept CA as `sslrootcert`, `channel_binding=require` and
  `require_auth=scram-sha-256`, which needs libpq 16 or later; `ehosctl doctor` checks the libpq
  `psql` uses. Its TLS and SCRAM run end to end with the instance, so a gateway without that
  instance's key can neither read the session nor take the password.
- **`ehosctl db tunnel`** prints the connection for a client of the person's choice. Many clients,
  those on JDBC among them, cannot give a name apart from the address they connect to, so they
  cannot check the name on the instance's certificate through a local port. The connection it prints
  therefore asks for the CA to be verified with the kept CA, not the name, and channel binding
  required. That check trusts every instance's certificate the data CA signed, not only this one's,
  so channel binding is what stops a gateway that also holds one instance's key.
- **Which clients qualify.** A client must verify the CA and enforce channel binding; for a JDBC
  tool, the pgjdbc it bundles must itself be 42.7.12 or later, which `ehosctl` cannot see. `ehosctl db
  tunnel` prints the connection in each client family's own words: for libpq and its clients
  (libpq 13 or later), `sslmode=verify-ca`, `sslrootcert` and `channel_binding=require`; for JDBC
  (pgjdbc 42.7.12 or later, the first release that does not silently fall back to plain SCRAM,
  CVE-2026-54291), `sslmode=verify-ca`, `sslrootcert` and `channelBinding=require`, since pgjdbc
  ignores a parameter it does not know. It says that a client which does not honour both can hand
  its session to a gateway that holds an instance's key. Other drivers qualify when they enforce
  both; the step names those it has tried.
- **On the person's machine**, `ehosctl` listens on the loopback address only. Any process of the
  person's machine can reach that listener while it is open; a session still asks for its password,
  which stops another user of the machine, but not a process of the person's own, which can read it.
  Neither listening only until `psql` connects nor a Unix socket closes this: the first breaks
  cancelling a query and `\connect`, and leaves a window a local process can win; libpq runs no TLS
  over the second.

### The instances

- **Their rules** admit the gateway's pods on 5432, in a rule of the chart's selecting every
  instance, as `ehos-data-from-environments` does. OpenBao's own way in is D-116's.
- **Connections kept for the applications.** Each instance sets `reserved_connections`, sized for its
  applications' roles and `ehos_sessions`'s connection limit of 3 together. The operator makes every
  application role, owner and runtime, and `ehos_sessions`, a member of
  `pg_use_reserved_connections`, so a session role never takes those slots and cannot keep OpenBao
  from ending a session. How large each application role's share is stays #536's to settle. The admission policy admits that membership beside `ehos_sessions`'s
  `pg_signal_backend` (D-116), and still refuses every other one (amending D-55).
- **Sessions' share of each instance.** `reserved_connections` can be set only when the instance
  starts, so the chart names it per instance, with the number of connections sessions may take
  there. The chart refuses an instance whose `superuser_reserved_connections`, reserved slots and
  sessions' share do not fit within its `max_connections`. The governance plane refuses a session
  that would take its instance past the sessions' share. That count is an upper bound: PostgreSQL
  admits a session's connection only while more slots are free than are reserved, and the
  applications use the unreserved slots first, so the instance can still refuse it, and `ehosctl`
  says so.
- **What that does not hold.**
  - Whether the applications' own connections fit among themselves is
    [#536](https://github.com/EmpoweredHouse/eh-os/issues/536), open: the reserved slots keep them
    from sessions, not from each other. An instance whose applications need more than the reserved
    slots competes with sessions for the rest; the sessions' share bounds how much they take.
  - A backend takes its slot before it signs in, so connections that never sign in can fill the
    reserved slots too, for `authentication_timeout` each, which each instance sets to five seconds.
    What reaches 5432 is the applications' pods, CloudNativePG's operator, OpenBao and the gateway,
    and the gateway bounds its connections per instance; so this is a way for one of those, a
    gateway taken over among them, to deny an instance, not for a stranger. Seeing it happen waits
    for the instances' inventory,
    [#1071](https://github.com/EmpoweredHouse/eh-os/issues/1071).
- **No prepared transactions.** Each instance keeps `max_prepared_transactions` at 0, so a session
  cannot leave a transaction that outlives its connection and holds a lock or its role.
- **Each sign-in is in the instance's log** (`log_connections` with `authorization`), so a line there
  leads to a session's role, and so to its person through EHOS's record. A failed sign-in is logged
  as an error in any case.

### A deployment comes first

- Before EHOS deploys to an application × environment, it refuses new database sessions there,
  under the lock that opening a session takes (as #553 does for role bindings), then ends the open
  ones with the reason `deployment`. Both levels end, because a read holds the locks that block
  `ALTER TABLE`, and every deployment does, because a workload may change its schema at boot as well
  as in its migration.
- A revocation OpenBao reports failed stops the deployment, with the reason, until it succeeds or
  the installation administrator ends the session's role through EHOS, an action of its own that is
  recorded. An outage of OpenBao or of the instance stops deployments to an application ×
  environment with an open database session until then. A revocation that fails at a lease's own
  expiry is reported to no one until the instances' inventory (#1071); the gateway has closed the
  session's tunnels by then, and `VALID UNTIL` refuses a new sign-in.
- New sessions are refused until the rollout is done. `ehosctl` says why a session ended or was
  refused.

### Not in this record

- **Port sessions**, [#1070](https://github.com/EmpoweredHouse/eh-os/issues/1070): D-116's
  `ehosctl tunnel`, the ports an application lets people reach, and the rules for them. Its record
  carries this record's production rule over to `ehos.port.reach`, so no port session is built under
  D-116's wider grant.
- **The instances' inventory**, [#1071](https://github.com/EmpoweredHouse/eh-os/issues/1071): finding
  a role neither an application nor an open session accounts for (D-116's "a later step may list the
  instance's roles"), and showing an instance whose connections run out.
- A second person's consent, or an expiring binding, for production's data (#1072).
- Recording what a session ran; and personal data beyond who may read it (#570, #574).

### Consequences

- Good, because the governance plane connects to what it did before. A flaw that makes it connect
  where it should not reaches no application's data.
- Good, because the instances stay off the network outside the cluster, and the gateway holds no
  password, no key that opens the data or issues a credential, and no OpenBao access.
- Good, because a session opens only for the client holding its key, which never leaves `ehosctl`,
  and a governance plane taken over after a person's first login on a machine cannot hand that
  person's client a false CA.
- Good, because a production environment's data is reached only by someone bound there by name, a
  binding that is recorded and visible until it is removed.
- Good, because sessions no longer hold back a deployment, and a session role never takes the
  connections kept for the applications; connections that never sign in still can, unseen until
  #1071.
- Good, because a person uses the PostgreSQL client they prefer through `ehosctl db tunnel`, and an
  open session survives a deployment of the console, whose server carries no tunnel.
- Bad, because there is one more part: a gateway with an address, a certificate and network rules
  of its own, and an internal listener on the governance plane.
- Bad, because the gateway's address is a new public surface. Mitigation: it serves one endpoint,
  which refuses a request without a client certificate before any other work, and holds nothing a
  request could read.
- Bad, because a gateway taken over reaches every instance's 5432 and can open connections that
  never sign in and deny an instance for as long as it does. One that also obtains an instance's key
  reads every session to that instance, with any client, and a `db tunnel` session to another
  instance whose client does not enforce channel binding.
- Bad, because `ehosctl` must be what opens a session: another tool cannot make the key pair. A
  client other than `psql` reaches the instance through `ehosctl db tunnel`, and must be recent
  enough to enforce channel binding.
- Bad, because a client through `db tunnel` checks that the data CA signed the instance, not which
  instance it is.
- Bad, because an administrator or an application's administrator now binds a role to themselves
  before reaching production's data, one more step, and no second person is asked.
- Bad, because every deployment ends the database sessions on its application × environment, and
  refuses new ones while it rolls out; and a failed revocation stops deployments there.
- Bad, because an instance's reserved slots change only with its restart, and its sessions' share
  only with an upgrade of the chart; a session the governance plane admits can still be refused by
  the instance.
- Bad, because `log_connections` logs every sign-in, the applications' too.
- Bad, because D-116's port sessions are not built yet, and a role nothing accounts for is not found
  yet.
- Neutral: what a governance plane taken over reaches is unchanged
  ([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)).
  It still mints any session for a key of its own, opens a person's session with the password it
  handed over, points a session at another instance, hands a false CA to a first login, and deploys
  any image.

### Confirmation

- **`test/cluster/governance_egress_test.exs`**, unchanged: the governance plane reaches no instance
  and no workload.
- **A cluster test of the gateway's rules.** From a gateway pod, an instance's 5432 and the
  governance plane's internal listener are reached; an instance's 8000, a workload, the governance
  plane's public listeners, the Kubernetes API and OpenBao are refused. From any pod but the ingress
  controller's, the gateway is refused; from any pod but the gateway's, the internal listener is.
- **A cluster test of a tunnel.**
  - Bytes pass both ways for the session's key.
  - A request with another key reserves no slot, and a session's slots are not taken by requests
    with its identifier and another key.
  - Removing the person's role binding while a session is open closes its tunnels within fifteen
    seconds (FM-20).
  - Refused: no client certificate, another key, another session's identifier, a malformed one, an
    ended or expired session, plain `ws`, and requests past the per-source bound.
  - With two gateway replicas resolving at once, a session never has more open WebSockets than its
    limit; a replica stopped without reporting releases its slots within thirty seconds.
  - A PROXY header from a pod other than the ingress controller's is not believed.
  - The tunnel closes within fifteen seconds of the session ending through the governance plane.
  - With the governance plane stopped, an open tunnel stays to its expiry and a new one is refused.
  - A client with `ehosctl db connect`'s settings refuses a server that is not the instance; a client
    with `db tunnel`'s, in libpq's words and in pgjdbc's, refuses a server the data CA did not sign,
    a server that answers without channel binding, and a server presenting another instance's real
    certificate and key.
  - `ehosctl` writes the session's private key nowhere on disk.
- **Opening a session** through the console, the API and `ehosctl` reaches the same decision (P-4),
  and a refusal asks OpenBao nothing and is recorded (FM-16, FM-21).
- **Reaching production** (P-6). A person bound `ehos.data_reader` at the whole platform or at an
  application is refused a session in a production environment and given one in an ephemeral one;
  so is an administrator with no binding there; a binding at that application × production
  environment opens one. An administrator bound at the platform can bind `ehos.data_reader` and
  `ehos.data_writer` to themselves at a production environment; an application's administrator can
  bind `ehos.data_reader` there and cannot bind `ehos.data_writer`.
- **The data CA.** A session's response naming a CA other than the one kept at login is refused by
  `ehosctl`, also after logging out and in again; a renewed certificate with the same key is taken;
  a new key is taken only with its fingerprint typed.
- **Admission.** A `DatabaseRole` membership of `pg_use_reserved_connections` is admitted; any other
  but `ehos_sessions`'s `pg_signal_backend` is refused.
- **The instances' settings.** `max_prepared_transactions` is 0, `authentication_timeout` five
  seconds and `log_connections` includes `authorization`, on every instance the chart makes.
- **Connections.** On an instance whose `max_connections` is small enough for sessions to fill the
  unreserved slots, an application still connects, and OpenBao still ends a session. A session past
  its instance's share is refused; a session the instance refuses is reported as such by `ehosctl`;
  the chart refuses an instance whose `superuser_reserved_connections`, reserved slots and share
  exceed `max_connections`.
- **A deployment comes first.** A deployment ends the open sessions on its application × environment;
  a session asked for while it starts is refused, never left open; a failed revocation stops it.
- Stage 14's closing test.

## Pros and cons of the options

### In the governance plane, its rule widened (D-144)

- Good, because no component is added.
- Bad, because a flaw short of a takeover reaches every instance.
- Bad, because long-lived connections run on the console's server, and a deployment of EHOS ends
  them all.

### A data gateway

- Good, because D-125 holds, the instances stay inside the cluster, and the part that reaches them
  holds nothing that opens them.
- Good, because sessions outlive a deployment of the console and scale apart from it.
- Bad, because it is one more component with an address of its own.

### The instance on the ingress, with a client certificate

- Good, because there is no tunnel: any client connects straight to the instance with a certificate
  and key the session issues, and PostgreSQL checks the certificate itself (`cert` in `pg_hba`).
- Good, because every client could verify the instance's real name, with no loss to `verify-ca`.
- Bad, because every instance's TLS handshake faces the internet: anyone can reach PostgreSQL's code
  before it authenticates and take its connection slots. The ingress controller can bound concurrent
  connections per source address even with TLS passed through, which narrows that but does not keep
  a stranger out.
- Bad, because routing by server name needs PostgreSQL's direct TLS negotiation
  (`sslnegotiation=direct`, libpq 17 or later), which limits clients more than channel binding does
  here (libpq 13).
- Bad, because a certificate's expiry, like `VALID UNTIL`, is checked only when a connection opens,
  so ending a session still needs OpenBao or EHOS to end its connections; and EHOS could not close a
  session's connections itself.

### An access proxy from outside

- Good, because Boundary and Teleport do this already, with recording.
- Bad, because each brings an identity and an audit system of its own beside EHOS's, which D-31's
  roles would have to be mapped into and D-39's record could not hold.
- Bad, because Boundary is under the Business Source License since 2023, and either is a large
  component to run, pin and follow for one tunnel.

### The person's API credential

- Good, because nothing new is issued.
- Bad, because the gateway would receive a credential that opens the console and the API, and a
  gateway taken over would collect them.

### A ticket

- Good, because it is simple, and opens only a tunnel.
- Bad, because it is a bearer secret for up to eight hours: copied from the person's machine or
  handed to someone, it opens the session.

### A key of the client's own

- Good, because nothing it hands out opens the session, and the key never leaves `ehosctl`.
- Bad, because only `ehosctl` can open a session, and the gateway terminates TLS itself to check it.

## More information

Decided under [#962](https://github.com/EmpoweredHouse/eh-os/issues/962). It replaces D-144, accepted
on 23 October 2026 and never merged (#964, closed unmerged). D-144's number is not reused.

- Stage 14's plan: [stage-14-reaching-an-applications-data-through-ehos.md](../plans/stage-14-reaching-an-applications-data-through-ehos.md).
- PostgreSQL 18, [connection settings](https://www.postgresql.org/docs/18/runtime-config-connection.html)
  and [libpq's connection parameters](https://www.postgresql.org/docs/18/libpq-connect.html).
- [CVE-2026-54291](https://app.opencve.io/cve/CVE-2026-54291): pgjdbc 42.7.4 to 42.7.11 fell back
  from channel binding silently.

Revisit if a session's bytes must be read to be recorded, which a protocol-aware gateway could do;
if an access proxy from outside comes to take EHOS's roles as its own; or if a client other than
`ehosctl` must open sessions.
