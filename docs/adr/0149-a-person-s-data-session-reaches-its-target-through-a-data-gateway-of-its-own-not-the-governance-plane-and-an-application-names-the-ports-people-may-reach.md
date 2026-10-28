---
status: proposed
date: 2026-10-28
decision-makers: [Emil]
consulted: ["#962", "#964", "#536", "#570", "#574", "#553", "#778", D-26, D-31, D-55, D-102, D-115, D-116, D-117, D-125, D-136, "PostgreSQL 18's reserved_connections, pg_use_reserved_connections, log_connections and libpq's channel_binding and require_auth", "OpenBao's ACL path globbing", "HashiCorp Boundary", "Teleport's database access"]
---

# D-149 · A person's data session reaches its target through a data gateway of its own, not the governance plane, and an application names the ports people may reach

Amends [D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)
(where the tunnel runs, how a client proves its session, which ports it reaches, who may read a
production environment, and what keeps sessions from taking an instance or holding back a
deployment), [D-26](0026-one-image-two-roles.md)
(two more roles of EHOS's image), [D-31](0031-roles-and-the-union-credential.md) (a binding wider than a production
environment does not grant three capabilities in it), [D-55](0055-operator-realises-environments-and-deployments.md)
(the memberships and roles the admission policy admits) and
[D-136](0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md)
(the rules for connections in that admission holds). Leaves
[D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)
as it is.

## Context and problem statement

D-116, accepted on 17 October 2026, lets a person open a session on an application's database or on
a port it serves. EHOS decides it from their roles, OpenBao makes and drops a PostgreSQL role of
their own, and the client reaches its target through a WebSocket tunnel that the governance plane's
server pipes to the instance or to the application's Service.

D-125, accepted two days later, lets the governance plane connect only to what its network rule
names, and not to another namespace's pods. Read against it on 23 October 2026, D-116's tunnel could
not be built. D-144, accepted the same day under #962, widened the governance plane's rule to every
instance's 5432 and every application's served ports; #964, which carried it, was never merged.

Read again on 28 October 2026, that answer costs more than it seemed:

- **A flaw short of a takeover reaches the data.** D-125 exists so that code made to connect where
  it should not reaches nothing beyond the governance plane's list. With D-144 such a flaw reaches
  every application's internal ports and every instance's PostgreSQL port, silently. D-115's
  concession is about a governance plane taken over, not about this.
- **Long-lived connections on the console's server.** A tunnel holds a connection there for up to
  eight hours, every byte of a large result passes through it, and every deployment of EHOS ends
  every session.
- **Every served port.** A port an application serves to its neighbours, often with no
  authentication because the cluster's network was its boundary, becomes reachable by people.
- **A bearer secret.** D-116's tunnel is opened with the person's API credential. Any design that
  opens it with something copyable lets a person hand a session to whoever they like, an agent
  among them, which D-116 refuses.

D-116 also left three of its own consequences for later:

- a role nothing removes, after a lost lease or a principal that writes OpenBao's roles;
- a session holding back a migration;
- sessions taking an instance's connections from its applications
  ([#536](https://github.com/EmpoweredHouse/eh-os/issues/536)).

## Decision drivers

1. Nothing short of taking over the governance plane reaches an application's data or ports:
   D-125 holds unchanged.
2. The part that carries a session's bytes holds no credential that opens the data, no key that
   issues one, and no access to OpenBao.
3. A session is used only by the client that opened it: nothing it hands out opens it elsewhere.
4. An application decides which of its ports people may reach; the network admits nothing else.
5. Sessions never hold back a deployment, and do not take the connections an instance keeps for its
   applications.
6. A role that neither an application nor an open session accounts for is found, whatever its name.
7. For the person, one command as before, and an open session that outlives a deployment of the
   console. For the console and the API, no long-lived connection and no load a stranger can cause.
8. Reading a production environment's data, its people's personal data among it, is granted for
   that environment by name, as writing anywhere is.
9. Standard tools do what they already do (D-116's driver 6), and each new part is small enough to
   read whole.

## Considered options

Where the tunnel runs:

1. **In the governance plane, its network rule widened** (D-144).
2. **A data gateway: a role of EHOS's image** that carries sessions and holds nothing else.
3. **An access proxy from outside**: HashiCorp Boundary, or Teleport's database access.

How a client proves its session to the tunnel:

1. **The person's API credential** (D-116).
2. **A ticket**: a random secret returned when the session opens.
3. **A key of the client's own**: `ehosctl` makes a key pair per session and proves it in TLS.

Which ports a port session reaches:

1. **Every entry of `serves`** (D-116).
2. **Only the entries the application marks for it**, in `ehos.yaml`.

## Decision outcome

- **A data gateway**, because it keeps D-125 whole and moves every long-lived connection off the
  console's server, while holding nothing that opens the data.
- **A key of the client's own**, because nothing it hands out is a secret: a copied session
  identifier opens nothing, and the gateway never sees the person's API credential.
- **Only the ports the application marks**, because the application knows which of its ports trust
  the cluster's network.

### Who may read a production environment

- **`ehos.data.read`, `ehos.data.write` and `ehos.port.reach` in a production environment hold only
  from a binding at that application × that environment.** A binding of `ehos.data_reader` or
  `ehos.port_user` at the whole platform or at an application still holds in every environment
  within it that is not production, and in no production one. The same holds for every role that
  holds them, `ehos.application_administrator` and `ehos.administrator` included (D-116 let an
  administrator bound on an application write in each of its environments). This is an exception to
  D-31's rule that a binding holds at every scope inside its own, for these three capabilities in
  production alone (amending D-116's table of roles).
- **Who may bind them there.** D-31's check that a binder holds what they bind counts the binder's
  roles at a wider scope, before this exception, and so does what the bindings page offers: an
  installation's administrator may bind `ehos.data_reader`, `ehos.data_writer` and `ehos.port_user`
  at a production environment, and an application's administrator `ehos.data_reader` and
  `ehos.port_user` there but not `ehos.data_writer`, themselves included. So reading production is self-service for those who
  administer it, and what it adds is a binding of its own, recorded and visible on the bindings page
  until it is removed, not a second person's consent. Asking for one, or a binding that expires, is
  a later decision.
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
- **What it reaches**, in a rule of the chart's:
  - the cluster's DNS;
  - the governance plane, on an internal listener;
  - the data instances in `ehos-data`, on 5432;
  - the pods labelled `app.kubernetes.io/component: workload` in the namespaces the operator made, on
    any port, narrowed by each workload's own rule below.
- **The governance plane's egress rule** (D-125) is unchanged. A rule of the chart's for
  connections in admits the gateway's pods and the inventory's, each named by its namespace and its
  pods, to the governance plane's internal listener, and nothing else to it. Where the governance
  plane has no rule for connections in today, the chart's new one keeps its other ports reachable as
  they are.

### The internal listener

- A listener of its own on the governance plane, over TLS with a certificate from a CA the chart
  names, which the gateway and the inventory verify. It serves the gateway's two calls (resolve a
  session, check it) and the inventory's report, and nothing of the console or the API.
- It accepts a caller by its projected service-account token, verified against the cluster with
  its audience (`TokenReview` or the issuer's keys, chosen on the step's issue, the result cached a
  few minutes at most). Each call takes one account by name: resolving and checking a session the
  gateway's, the report the inventory's.
- It runs on a pool and a concurrency limit of its own, so the gateway's calls cannot take the
  console's database connections.

### A session's key

- **Opening a session** is as D-116 says, through the governance plane, with the person's API
  credential. `ehosctl` makes a key pair for the session and sends its public half. The response
  carries the session's identifier, which is not a secret.
- **The client opens a tunnel** at the gateway's address over `wss` only: one WebSocket per TCP
  connection, as D-116 says, presenting a TLS client certificate for that key, self-signed, and the
  session's identifier. The private key stays in `ehosctl`'s memory and is never written to disk.
- **The gateway asks the governance plane** for the session's target, its key and when it expires.
  It refuses a client whose certificate is not for that key, and connects only to the target: an
  instance's read-write service on 5432, or an application's Service on a marked port. The target
  comes from the session, never from the request.
- **Every fifteen seconds** the gateway asks again. The governance plane runs D-116's check: the
  session's row, the person's role bindings, the person not disabled. The gateway closes the
  session's tunnels when the answer is no and when the session expires, and reports each close, with
  its reason, until the governance plane acknowledges it.
- **While the governance plane does not answer**, as during its own deployment, the gateway refuses
  new tunnels. It keeps a database session's open tunnels to their known expiry: a revocation the
  governance plane decided reaches OpenBao, which ends the session's connections and role on its
  own. A port session has no such second end, so its tunnels close after five minutes without an
  answer, longer than a deployment of the console takes.
- **Before calling the governance plane** the gateway refuses a request with no client certificate
  or a malformed identifier, and bounds requests per source address and in all.
- **The governance plane counts** a session's open WebSockets when it resolves one, from what each
  gateway replica reports with its checks; a replica's count not reported for thirty seconds lapses,
  so a replica that dies does not hold a person's slots. The limits per session (D-116's numbers) and
  per instance hold however many gateway replicas run.
- **The gateway logs** each tunnel's open and close: session, source address, bytes each way.

### What a database client must check

- **`ehosctl` keeps the data CA** it is given the first time it logs in to an installation, in its
  own configuration, beyond logging out and in again, and uses that one for every session. A
  session's response that names another CA is refused. `ehosctl` pins the CA's public key, not its
  certificate, so cert-manager renewing the certificate on its schedule changes nothing; the data
  CA's Certificate keeps its key (`rotationPolicy: Never`). The key changes only when the
  installation administrator rotates it, with the old and new CAs trusted side by side while the
  instances are signed again; the administrator reads the new key's fingerprint from the cluster,
  never from the console, and gives it to people by a way the governance plane does not carry;
  `ehosctl` takes the new key only when the person types that fingerprint. So a
  governance plane taken over after a person's first login on a machine cannot hand that person's
  client a false CA and read their session. What it does not hold:
  - a first login on a machine, a new machine or a new person, after the governance plane was taken
    over, trusts what it is given;
  - the response still names the instance, so a governance plane taken over can point a session at
    another instance whose certificate the data CA signed, and the person reads or writes the wrong
    data without an error; the pin holds only while nothing the governance plane steers can obtain a
    certificate from the data CA, which is cert-manager's in `ehos-data`, where the governance plane
    writes nothing;
  - the governance plane hands the session's password to the person's client and names the
    session's key to the gateway, so it can open the person's session itself; a line in the instance's log names a session's
    role, not proof that its person acted (D-115).

- `ehosctl db connect` and the connection `ehosctl db tunnel` prints carry `sslmode=verify-full`,
  the data CA as `sslrootcert`, `channel_binding=require` and `require_auth=scram-sha-256`. With
  them, the client's TLS and SCRAM run end to end with the instance, so the gateway can neither read
  the session nor take the password.
- A client given the connection without them may let the gateway answer for the instance and ask
  for the password in clear. `ehosctl db tunnel` says so when it prints the connection.

### Which ports a person may reach

- **`serves[].tunnel`**, `false` by default, in the next version of `ehos.yaml`. A port session
  reaches only an entry marked `true`, and never the health port, which no entry may use.
- **The operator writes**, for each application with a marked entry, a rule in its environment
  admitting the gateway's pods to the marked ports only, beside the rule admitting the ingress
  controller to the public ones. An application with no marked entry gets no such rule.
- **Admission holds** those rules (amending D-136, which holds only rules for a pod's way out). In
  an environment, a rule the operator writes that admits connections in from outside the namespace
  names each peer as a `namespaceSelector` on exactly one namespace by name together with a
  `podSelector`: the ingress controller's pods in its namespace, or the gateway's in `ehos-system`.
  A `podSelector` alone selects the environment's own pods, which an application could label like
  the gateway's; an `ipBlock`, and a rule with no peer, admit every source. Admission does not check
  which ports the rule names; the operator's code and its tests do.
- **`ehosctl` verifies the gateway's certificate** against the CA it trusts for the console, so an
  impostor cannot pose as the gateway for a port session.
- **On the person's machine**, `ehosctl db connect`, `db tunnel` and `tunnel` listen on the loopback
  address only, `ehosctl tunnel` under a host name of the tunnel's own
  (`<application>-<environment>.localhost`). The key protects the way to the gateway, not that
  listener: any process of the person's machine can use it while it is open, and a
  page in the person's browser can reach it by rebinding a name to the loopback address. A database
  session still asks for its password, which stops another user of the machine and a page in the
  browser, which cannot speak PostgreSQL's protocol, but not a process of the person's own, which
  can read it. Ports the
  application marks must authenticate what they serve, as a public one does. Neither listening only
  until `psql` connects nor a Unix socket closes this: the first breaks cancelling a query and
  `\connect`, which open a new connection, and leaves a window a local process can win; libpq runs
  no TLS over the second, and the session's TLS and channel binding must reach the instance.

### The instances

- **Their rules** admit the gateway's pods, and the inventory's, on 5432, in a rule of the chart's
  selecting every instance, as `ehos-data-from-environments` does. OpenBao's own way in is D-116's.
- **Connections kept for the applications.** Each instance sets `reserved_connections`. The operator
  makes every application role, owner and runtime, and `ehos_sessions`, a member of
  `pg_use_reserved_connections`, so a session role never takes those slots and OpenBao can always
  end a session; so is `ehos_inventory`. The admission policy admits that membership beside `ehos_sessions`'s
  `pg_signal_backend` (D-116), and still refuses every other one (amending D-55).
- **No prepared transactions.** Each instance keeps `max_prepared_transactions` at 0, so a session
  cannot leave a transaction that outlives its connection and holds a lock or its role.
- **What that does not hold.** A backend takes its slot before it signs in, so connections that
  never sign in can fill the reserved slots too, for `authentication_timeout` each, which each
  instance sets to five seconds, to shorten how long such a connection holds one. What reaches 5432 is the applications' pods, CloudNativePG's operator,
  OpenBao, the gateway and the inventory, and the gateway bounds its connections per instance; so
  this is a way for one of those, a gateway taken over among them, to deny an instance, not for a
  stranger. A pooler in front of every instance could bound connections per source, at the cost of
  one more part on every connection the applications make; instead it is seen. The inventory also
  reports each instance's connections in use, and the governance plane shows the installation
  administrator an instance whose unreserved slots are four fifths taken. `ehos_inventory` is a
  member of `pg_use_reserved_connections` too, so it reports from a full instance; a flood of
  connections that never sign in, five seconds each, shows only if it lasts.
- **Sessions' share of each instance.** `reserved_connections` can be set only when the instance
  starts, so the chart names it per instance, with the number of connections sessions may take
  there. The chart refuses an instance whose `superuser_reserved_connections`, reserved slots,
  sessions' share and the inventory's one connection do not fit within its `max_connections`. The
  governance plane refuses a session that would take its instance past the sessions' share, whatever
  the installation's limit on sessions per instance says. That count is an upper bound: PostgreSQL
  admits a session's connection only while more slots are free than are reserved, and the
  applications use the unreserved slots first, so the instance can still refuse it, and `ehosctl`
  says so.
- **What it does not hold.** Whether the applications' own connections fit among themselves is
  [#536](https://github.com/EmpoweredHouse/eh-os/issues/536), open: the reserved slots keep them from
  sessions, not from each other. And an instance whose applications need more than the reserved
  slots competes with sessions for the rest: the sessions' share bounds how much they take, it does
  not keep them from taking what the applications would have used. A budget that refused a resource binding past the reserved slots
  would refuse ephemeral environments at the chart's defaults, where a binding's roles may take 25
  connections of 100.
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
  environment with an open database session until then.
- New sessions are refused until the rollout is done. `ehosctl` says why a session ended or was
  refused.

### A role nothing accounts for

- **The inventory** is EHOS's image started with `EHOS_ROLE=inventory`, a CronJob of the chart's in
  `ehos-data` every five minutes, with a service account bound to no role.
- It signs in to each instance's `apps` database as `ehos_inventory`, a `DatabaseRole` the operator
  writes with sign-in, a connection limit of 1 and membership of `pg_use_reserved_connections` alone,
  which the admission policy admits by exactly that name and those attributes (amending D-55), and
  which the governance plane expects of it. It sets its own statement timeout on its
  connection. Its password is in a Secret in `ehos-data` that only the inventory mounts. A rule of
  the chart's lets it reach the instances on 5432 and the governance plane's internal listener, and
  nothing else.
- It reads the catalogue only: every role with its attributes, its memberships and who granted
  them, and the connections in use, and sends that to the governance plane's internal listener.
- **The governance plane compares** each role with what EHOS expects of it: each application's owner
  and runtime roles, `ehos_sessions`, `ehos_inventory`, the instance's own (`postgres`, `apps_owner`,
  CloudNativePG's `streaming_replica`) and PostgreSQL's predefined `pg_` roles, each with the
  attributes and memberships it should hold, and the role of each open session. A role it does not
  account for, whatever its name, or one holding more than it should, is recorded when two reports
  in a row show it (so a session being opened is not one) and shown to the installation
  administrator, who acts on it. EHOS drops nothing itself: a stray role is evidence of what made it.
- **A report that does not come** is shown too: an instance with no report for fifteen minutes,
  whether the CronJob failed, was suspended or was removed, or the instance had no connection to
  give.
- The gateway has no part in this, so a gateway taken over cannot hide a role. Whoever can start a
  pod under the inventory's account in `ehos-data` can send a false report; that is the cluster's
  own access, or the operator's, which already reaches every application's data.

### Consequences

- Good, because the governance plane connects to what it did before. A flaw that makes it connect
  where it should not reaches no application's data or port.
- Good, because the gateway holds no password, no key that opens the data or issues a credential,
  and no OpenBao access, and a client that keeps
  `ehosctl`'s settings gives it nothing to take.
- Good, because a session opens only for the client holding its key, which never leaves `ehosctl`,
  and a governance plane taken over after a person's first login cannot hand that person's client a
  false CA.
- Good, because a production environment's data is read only by someone bound there by name, a
  binding that is recorded and visible until it is removed.
- Good, because an application chooses which ports people may reach, in its `ehos.yaml`, in the
  review of every deployment.
- Good, because sessions no longer hold back a deployment or take the connections kept for the
  applications, and a role nothing accounts for is found.
- Good, because an open session survives a deployment of the console, and the console's server
  carries no tunnel.
- Bad, because there are two more parts: a gateway with an address, a certificate and network
  rules of its own, and an inventory with a role on every instance; an internal listener on the
  governance plane; and rules on the ingress controller, the instances and each marked workload.
- Bad, because the gateway's address is a new public surface. Mitigation: it serves one endpoint,
  which refuses a request without a client certificate before any other work, and holds nothing a
  request could read.
- Bad, because a gateway taken over reaches every instance's 5432 and every marked port. On 5432 it
  can open connections that never sign in and deny an instance for as long as it does, and it reads
  a session whose client dropped `ehosctl`'s settings. A marked port speaks whatever the application
  speaks, often plain HTTP inside the cluster, and the gateway reads it.
- Bad, because `ehosctl` must be what opens a session: another tool cannot make the key pair. A
  person who wants another client uses `ehosctl db tunnel` and points the client at it.
- Bad, because `ehos.yaml` gets a new version, and the template and `eh_os_contract_auth` carry it.
- Bad, because every deployment ends the database sessions on its application × environment, and
  refuses new ones while it rolls out.
- Bad, because the inventory role can sign in to every instance's `apps` database with PUBLIC's
  rights there: the catalogue, `pg_stat_activity`, temporary tables. Its password sits in
  `ehos-data` beside the others.
- Bad, because a port session's open tunnels close five minutes into an outage of the governance
  plane, and a failed revocation stops deployments.
- Bad, because `log_connections` logs every sign-in, the applications' too.
- Bad, because an administrator or an application's administrator now binds a role to themselves
  before reading production, one more step, and no second person is asked.
- Bad, because an instance's reserved slots change only with its restart, and its sessions' share
  only with an upgrade of the chart; a session the governance plane admits can still be refused by
  the instance.
- Bad, because `ehosctl`'s listeners are open to the person's other processes while they run, and
  the first login on a machine trusts the CA it is given.
- Neutral: what a governance plane taken over reaches is unchanged
  ([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)).
  It still mints any session for a key of its own, opens a person's session with the password it
  passed, points a session at another instance, hands a false CA to a first login, and deploys any
  image.

### Confirmation

- **`test/cluster/governance_egress_test.exs`**, unchanged: the governance plane reaches no instance
  and no workload.
- **A cluster test of the gateway's rules.** From a gateway pod:
  - reached: an instance's 5432, a marked port, the governance plane's internal listener;
  - refused: an unmarked port, the health port, an instance's 8000, the governance plane's public
    listeners, the Kubernetes API and OpenBao.
  - From any pod but the ingress controller's, the gateway is refused; from any pod but the
    gateway's and the inventory's, the internal listener is.
- **A cluster test of a tunnel.**
  - Bytes pass both ways for the session's key.
  - Refused: no client certificate, another key, another session's identifier, an ended or expired
    session, and plain `ws`.
  - The tunnel closes within fifteen seconds of the session ending through the governance plane.
  - With the governance plane stopped, an open tunnel stays to its expiry and a new one is refused.
  - A database client with `ehosctl`'s settings refuses a server that is not the instance.
- **Admission.** An environment's rule for connections in whose peer is a `podSelector` alone, an
  `ipBlock`, another namespace or other pods, or which has no peer, is refused. A `DatabaseRole`
  membership other than `pg_use_reserved_connections`, and `ehos_sessions`'s `pg_signal_backend`, is
  refused; `ehos_inventory` with any other attribute is refused.
- **Connections.** On an instance whose `max_connections` is small enough for sessions to fill the
  unreserved slots, an application still connects, and OpenBao still ends a session.
- **A deployment comes first.** A deployment ends the open sessions on its application × environment;
  a session asked for while it starts is refused, never left open; a failed revocation stops it.
- **A stray role.** A role made by hand, under any name, and an application's role given a membership
  it should not hold, are each recorded within two runs of the inventory; an instance whose reports
  stop is shown within fifteen minutes. The report endpoint refuses the gateway's account, and the
  session endpoints the inventory's.
- **Reading production.** A person bound `ehos.data_reader` at the whole platform or at an
  application is refused a session in a production environment and given one in an ephemeral one;
  so is an administrator with no binding there; an `ehos.port_user` bound at the platform or the
  application is refused a port session there; a binding at that application × production
  environment opens one. An administrator bound at the platform can bind `ehos.data_reader` to
  themselves at a production environment; an application's administrator can bind
  `ehos.data_reader` and `ehos.port_user` there and cannot bind `ehos.data_writer`.
- **The data CA.** A session's response naming a CA other than the one kept at login is refused by
  `ehosctl`, also after logging out and in again; a renewed certificate with the same key is taken;
  a new key is taken only with its fingerprint typed.
- **Sessions' share.** A session past its instance's share is refused; a session the instance
  refuses is reported as such by `ehosctl`; the chart refuses an instance whose
  `superuser_reserved_connections`, reserved slots, share and inventory exceed `max_connections`; an instance whose unreserved slots are four fifths taken
  is shown, also when they are all taken.
- **A silent governance plane.** A database session's tunnel stays open; a port session's closes
  after five minutes.
- Stage 14's closing test, with `ehosctl tunnel` refused an unmarked port.

## Pros and cons of the options

### In the governance plane, its rule widened (D-144)

- Good, because no component is added.
- Bad, because a flaw short of a takeover reaches every instance and every served port.
- Bad, because long-lived connections run on the console's server, and a deployment of EHOS ends
  them all.

### A data gateway

- Good, because D-125 holds, and the part that reaches the data holds nothing that opens it.
- Good, because sessions outlive a deployment of the console and scale apart from it.
- Bad, because it is one more component with an address of its own.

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
  handed to someone, it opens the session, and for a port session that is all it takes.

### A key of the client's own

- Good, because nothing it hands out opens the session, and the key never leaves `ehosctl`.
- Bad, because only `ehosctl` can open a session, and the gateway terminates TLS itself to check it.

### Every entry of `serves`

- Good, because no field is added.
- Bad, because a port that trusts the cluster's network becomes reachable by people, and the
  application cannot say no.

### Only the marked entries

- Good, because the application decides, in the file its deployment is reviewed by.
- Bad, because a new version of `ehos.yaml`.

## More information

Decided under [#962](https://github.com/EmpoweredHouse/eh-os/issues/962). It replaces D-144, accepted
on 23 October 2026 and never merged (#964, closed unmerged). D-144's number is not reused.

- Stage 14's plan: [stage-14-reaching-an-applications-data-through-ehos.md](../plans/stage-14-reaching-an-applications-data-through-ehos.md).
- PostgreSQL 18, [connection settings](https://www.postgresql.org/docs/18/runtime-config-connection.html)
  (`reserved_connections` and `pg_use_reserved_connections` since PostgreSQL 16) and
  [libpq's connection parameters](https://www.postgresql.org/docs/18/libpq-connect.html)
  (`channel_binding`, `require_auth`).

Not in this record:

- recording what a session ran;
- personal data beyond who may read it
  ([#570](https://github.com/EmpoweredHouse/eh-os/issues/570),
  [#574](https://github.com/EmpoweredHouse/eh-os/issues/574)).

Revisit if a session's bytes must be read to be recorded, which a protocol-aware gateway could do;
if an access proxy from outside comes to take EHOS's roles as its own; or if a client other than
`ehosctl` must open sessions.
